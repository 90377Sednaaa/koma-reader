import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/crash_log_service.dart';
import '../../services/manga_preferences.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/pressable.dart';
import '../../widgets/skeleton.dart';
import '../detail/cloudflare_solve_flow.dart';
import '../detail/detail_screen.dart';
import 'global_search_controller.dart';

export 'global_search_controller.dart'
    show GlobalRailStatus, GlobalSourceResult;

/// The rail's content slot. It is deliberately the SAME for every status.
///
/// The All-sources list is a vertical list of these rails, and a source that
/// answers "nothing" used to collapse from ~258 px to ~119 px. Community
/// extensions resolve one after another, so scrolling to the bottom made the
/// scroll extent shrink repeatedly under the reader - the list kept
/// re-settling and visibly bounced up and down. A fixed slot means a rail
/// resolving can never move its neighbours.
const double _kRailContentHeight = 196;

class GlobalSourceRail extends StatefulWidget {
  const GlobalSourceRail({
    super.key,
    required this.source,
    required this.query,
    this.mihonFilters,
    required this.onOpenSource,
    this.result,
    this.onRetry,
    this.onSolveCloudflare,
    this.isPinned = false,
    this.onTogglePin,
  });

  final ChapterSource source;
  final String query;

  /// Serialized community-extension filters, keyed by the adapter's source id.
  final Map<String, List<Map<String, dynamic>>>? mihonFilters;
  final VoidCallback onOpenSource;

  /// When provided (controlled mode via [GlobalSearchController]), this widget
  /// acts as a pure presentational view and does not run its own fetches.
  final GlobalSourceResult? result;
  final VoidCallback? onRetry;
  final VoidCallback? onSolveCloudflare;
  final bool isPinned;
  final VoidCallback? onTogglePin;

  @override
  State<GlobalSourceRail> createState() => _GlobalSourceRailState();
}

class _GlobalSourceRailState extends State<GlobalSourceRail>
    with AutomaticKeepAliveClientMixin {
  GlobalRailStatus _status = GlobalRailStatus.loading;
  List<SourceEntry> _rawEntries = const [];
  List<SourceEntry> _entries = const [];
  int _searchGen = 0;
  MangaMetadataService? _metadataService;
  CatalogProvider? _catalog;

  /// The source's own failure text, when it reported one. A Cloudflare block
  /// is actionable (a challenge can be solved) while a dead host is not, so
  /// the rail needs the reason to offer the right action.
  String? _errorMessage;

  bool get _isControlled => widget.result != null;

  GlobalRailStatus get _effectiveStatus =>
      _isControlled ? widget.result!.status : _status;
  List<SourceEntry> get _effectiveEntries =>
      _isControlled ? widget.result!.entries : _entries;
  String? get _effectiveErrorMessage =>
      _isControlled ? widget.result!.errorMessage : _errorMessage;

  /// Keep standalone rails alive while scrolling; controlled rails get their
  /// state directly from [GlobalSearchController] so they don't need keep-alive.
  @override
  bool get wantKeepAlive => !_isControlled;

  @override
  void initState() {
    super.initState();
    if (!_isControlled) {
      _metadataService = MangaMetadataService.instance
        ..addListener(_onFilterContextChanged);
      _fetch();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isControlled) return;
    CatalogProvider? nextCatalog;
    try {
      nextCatalog = Provider.of<CatalogProvider>(context, listen: false);
    } catch (_) {
      nextCatalog = null;
    }
    if (!identical(_catalog, nextCatalog)) {
      _catalog?.removeListener(_onFilterContextChanged);
      _catalog = nextCatalog;
      _catalog?.addListener(_onFilterContextChanged);
    }
  }

  @override
  void dispose() {
    _metadataService?.removeListener(_onFilterContextChanged);
    _catalog?.removeListener(_onFilterContextChanged);
    super.dispose();
  }

  void _onFilterContextChanged() {
    if (!mounted) return;
    if (_status != GlobalRailStatus.success &&
        _status != GlobalRailStatus.filtered) {
      return;
    }
    _prefetchUntagged(_rawEntries);
    final filtered = _applyPreferences(_rawEntries);
    final nextStatus = _rawEntries.isEmpty
        ? GlobalRailStatus.empty
        : (filtered.isEmpty
            ? GlobalRailStatus.filtered
            : GlobalRailStatus.success);
    if (nextStatus != _status || !listEquals(filtered, _entries)) {
      setState(() {
        _status = nextStatus;
        _entries = filtered;
      });
    }
  }

  @override
  void didUpdateWidget(covariant GlobalSourceRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isControlled) return;
    if (oldWidget.query != widget.query ||
        oldWidget.source.id != widget.source.id ||
        oldWidget.mihonFilters != widget.mihonFilters) {
      _fetch();
    }
  }

  Map<String, dynamic> _buildParams() {
    // Community extensions carry their serialized filter list under
    // `filters`; `MihonSourceAdapter.searchPage` reads exactly that key.
    final Map<String, dynamic> base;
    if (widget.source.id.startsWith('mihon_')) {
      final filters = widget.mihonFilters?[widget.source.id];
      base = filters == null || filters.isEmpty
          ? const <String, dynamic>{}
          : <String, dynamic>{'filters': filters};
    } else {
      base = const <String, dynamic>{};
    }
    CatalogProvider? catalog = _catalog;
    if (catalog == null) {
      try {
        catalog = Provider.of<CatalogProvider>(context, listen: false);
      } catch (_) {}
    }
    return catalog == null
        ? base
        : catalog.preferenceExtraParamsFor(widget.source.id, existing: base);
  }

  String _toTitleCase(String text) {
    if (text.isEmpty) return text;
    return text
        .split(' ')
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  List<SourceEntry> _applyPreferences(List<SourceEntry> entries) {
    try {
      final catalog = Provider.of<CatalogProvider>(context, listen: false);
      final prefs = catalog.mangaPreferences;
      if (prefs == null ||
          (prefs.hiddenTypes.isEmpty &&
              prefs.hiddenGenres.isEmpty &&
              prefs.showNsfw)) {
        return entries;
      }
      return [
        for (final entry in entries)
          if (isEntryVisible(
            entry,
            hiddenTypes: prefs.hiddenTypes,
            hiddenGenres: prefs.hiddenGenres,
            showNsfw: prefs.showNsfw,
            sourceIsNsfw: catalog.isSourceNsfw(entry.sourceId),
          ))
            entry,
      ];
    } catch (_) {
      return entries;
    }
  }

  Future<void> _fetch() async {
    final gen = ++_searchGen;
    final query = widget.query.trim();
    final params = _buildParams();

    if (query.isEmpty && params.isEmpty) {
      if (mounted && gen == _searchGen) {
        setState(() {
          _status = GlobalRailStatus.empty;
          _rawEntries = const [];
          _entries = const [];
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _status = GlobalRailStatus.loading;
        _errorMessage = null;
      });
    }

    try {
      var result = await widget.source.searchPage(query, extraParams: params, page: 1).timeout(const Duration(seconds: 12));
      if (result.entries.isEmpty && query.isNotEmpty) {
        final titleCase = _toTitleCase(query);
        if (titleCase != query) {
          final retry = await widget.source.searchPage(titleCase, extraParams: params, page: 1).timeout(const Duration(seconds: 12));
          if (retry.entries.isNotEmpty) {
            result = retry;
          }
        }
      }

      if (!mounted || gen != _searchGen) return;
      _rawEntries = result.entries;
      _prefetchUntagged(_rawEntries);
      final filtered = _applyPreferences(_rawEntries);

      setState(() {
        // A source can answer "no entries" AND report why (a Cloudflare
        // challenge arrives as a typed error field, not an exception). Showing
        // that as "No results found" hides the one failure the rail can fix.
        final failure = widget.source.lastError;
        if (result.entries.isEmpty &&
            failure != null &&
            failure.trim().isNotEmpty) {
          _status = GlobalRailStatus.error;
          _errorMessage = failure;
          _rawEntries = const [];
          _entries = const [];
        } else if (filtered.isEmpty) {
          // An empty answer and "everything was filtered out" look the same
          // in the list but mean opposite things - never report a preference
          // hide as "No results found".
          _status = result.entries.isEmpty
              ? GlobalRailStatus.empty
              : GlobalRailStatus.filtered;
          _entries = const [];
        } else {
          _status = GlobalRailStatus.success;
          _entries = filtered;
        }
      });
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'GlobalSourceRail',
        context: 'searchPage(${widget.source.id})',
      );
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _status = GlobalRailStatus.error;
        _rawEntries = const [];
        _entries = const [];
        _errorMessage = widget.source.lastError ?? e.toString();
      });
    }
  }

  void _prefetchUntagged(List<SourceEntry> entries) {
    if (entries.isEmpty || _metadataService == null) return;
    CatalogProvider? catalog = _catalog;
    if (catalog == null && mounted) {
      try {
        catalog = Provider.of<CatalogProvider>(context, listen: false);
      } catch (_) {}
    }
    final prefs = catalog?.mangaPreferences;
    if (prefs == null || prefs.isDefault) return;
    final needMeta = <SourceEntry>[];
    for (final e in entries) {
      if (needMeta.length >= 48) break;
      final cached = _metadataService!.getFilterMetadataForEntry(e);
      if (cached != null && (cached.id > 0 || cached.format.isNotEmpty)) {
        if (prefs.hiddenGenres.isNotEmpty &&
            cached.id > 0 &&
            !cached.tagsFetched) {
          needMeta.add(e);
        }
        continue;
      }
      final needsFormat =
          prefs.hiddenTypes.isNotEmpty && inferEntryFormat(e) == null;
      final needsGenres = prefs.hiddenGenres.isNotEmpty && e.genres.isEmpty;
      if (needsFormat || needsGenres) {
        needMeta.add(e);
      }
    }
    if (needMeta.isNotEmpty) {
      unawaited(
        _metadataService!.prefetchForPreferences(
          needMeta,
          limit: 48,
          requireTags: prefs.hiddenGenres.isNotEmpty,
          sourceResolver: catalog?.sourceFor,
        ),
      );
    }
  }

  /// True when the failure is a Cloudflare challenge on a community extension:
  /// the one error this rail can actually clear, by solving it.
  bool get _canSolveCloudflare =>
      widget.source is MihonSourceAdapter &&
      (_effectiveErrorMessage?.toLowerCase().contains('cloudflare') ?? false);

  Future<void> _solveChallenge() async {
    if (widget.onSolveCloudflare != null) {
      widget.onSolveCloudflare!();
      return;
    }
    final source = widget.source;
    if (source is! MihonSourceAdapter) return;
    final solved = await solveCloudflareForSource(context, source);
    if (!mounted) return;
    if (solved) {
      if (_isControlled) {
        widget.onRetry?.call();
      } else {
        unawaited(_fetch());
      }
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('The challenge is still blocking this source.'),
      ),
    );
  }

  void _handleRetry() {
    if (_isControlled) {
      widget.onRetry?.call();
    } else {
      unawaited(_fetch());
    }
  }

  String _sourceSubtitle() {
    if (widget.source.id == 'local') return 'On-device';
    if (widget.source is MihonSourceAdapter) return 'Extension';
    return 'Source';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = context.komaColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header Row
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOpenSource,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.source.name,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _sourceSubtitle(),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textMuted,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.onTogglePin != null) ...[
                PressableScale(
                  onTap: widget.onTogglePin!,
                  child: Tooltip(
                    message: widget.isPinned ? 'Unpin source' : 'Pin source',
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: widget.isPinned
                              ? colors.primary.withValues(alpha: 0.35)
                              : context.komaHairline(
                                  Colors.white.withValues(alpha: 0.08)),
                        ),
                      ),
                      child: Icon(
                        widget.isPinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 16,
                        color: widget.isPinned
                            ? colors.primary
                            : colors.textMuted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              PressableScale(
                onTap: widget.onOpenSource,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
                    ),
                  ),
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 18,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),

        // Rail Content
        switch (_effectiveStatus) {
          GlobalRailStatus.loading => _buildLoadingShimmer(context),
          GlobalRailStatus.empty => _buildEmptyState(colors),
          GlobalRailStatus.filtered => _buildFilteredState(colors),
          GlobalRailStatus.error => _buildErrorState(colors),
          GlobalRailStatus.success => _buildSuccessRail(context, colors),
        },
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildLoadingShimmer(BuildContext context) {
    return SizedBox(
      height: _kRailContentHeight,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, _) => const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ShimmerBox(
              width: 110,
              height: 148,
              borderRadius: 12,
            ),
            SizedBox(height: 8),
            ShimmerBox(
              width: 80,
              height: 12,
              borderRadius: 4,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(dynamic colors) {
    return SizedBox(
      height: _kRailContentHeight,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off_rounded, size: 16, color: colors.textMuted),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'No results found',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilteredState(dynamic colors) {
    return SizedBox(
      height: _kRailContentHeight,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.tune_rounded, size: 16, color: colors.primary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Hidden by Comic Preferences',
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'This source returned titles, but your format or genre filters hid them.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState(dynamic colors) {
    final solve = _canSolveCloudflare;
    return SizedBox(
      height: _kRailContentHeight,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 16,
                    color: AppColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      solve
                          ? 'Blocked by a Cloudflare challenge'
                          : 'Could not search source',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: colors.textMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (solve)
                    _railAction(
                      colors,
                      'Solve challenge',
                      _solveChallenge,
                      filled: true,
                    ),
                  _railAction(colors, 'Retry', _handleRetry),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _railAction(
    dynamic colors,
    String label,
    VoidCallback onTap, {
    bool filled = false,
  }) {
    return PressableScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: filled ? 0.18 : 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: colors.primary.withValues(alpha: filled ? 0.40 : 0.25),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colors.primary,
          ),
        ),
      ),
    );
  }

  Widget _buildSuccessRail(BuildContext context, dynamic colors) {
    BookmarkProvider? bookmarks;
    try {
      bookmarks = context.watch<BookmarkProvider?>();
    } catch (_) {}
    return SizedBox(
      height: _kRailContentHeight,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: _effectiveEntries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final entry = _effectiveEntries[index];
          final inLibrary = bookmarks != null &&
              bookmarks.isBookmarkedKey(
                Bookmark.keyFor(
                  prefix: widget.source.keyPrefix,
                  key: entry.key,
                ),
              );
          final heroTag = coverHeroTag(
            section: 'search',
            sourceId: entry.sourceId,
            key: entry.key,
          );

          return PressableScale(
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MangaDetailScreen(),
                  settings: RouteSettings(
                    arguments: DetailArgs(
                      entry: entry,
                      heroTag: heroTag,
                    ),
                  ),
                ),
              );
            },
            child: SizedBox(
              width: 110,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CoverHero(
                    tag: heroTag,
                    borderRadius: 12,
                    child: Container(
                      width: 110,
                      height: 148,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          CoverImage(
                            url: entry.coverUrl,
                            nativeSourceId:
                                mihonNativeSourceIdFrom(entry.sourceId),
                            borderRadius: 12,
                            fit: BoxFit.cover,
                          ),
                          if (inLibrary) ...[
                            Positioned.fill(
                              child: ColoredBox(
                                color: Colors.black.withValues(alpha: 0.40),
                              ),
                            ),
                            Positioned(
                              bottom: 6,
                              left: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: context.komaColors.primary,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'In library',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
