import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/catalog_provider.dart';

import '../models/bookmark.dart';
import '../providers/bookmark_provider.dart';
import '../services/chapter_source.dart';
import '../services/koma_expressions.dart';
import '../services/manga_preferences.dart';
import '../services/metadata/manga_metadata_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'cover_image.dart';
import 'skeleton.dart';
import 'source_entry_card.dart';
import 'stagger_in.dart';

/// Paginated two-column source-entry grid with infinite scroll.
///
/// [loader] receives the next page number (1-based) and returns a
/// [SourceFeedPage]. The page's [SourceFeedPage.hasMore] is the source's
/// own continuation signal and is authoritative: the grid keeps loading
/// pages while it is true and stops the moment it is false. An empty
/// batch always ends the list (defensive), so a batch shrunk by
/// preference filtering can never stop the scroll.
class InfiniteSourceGrid extends StatefulWidget {
  const InfiniteSourceGrid({
    super.key,
    required this.loader,
    this.emptyIcon = Icons.search_off_rounded,
    this.emptyText = 'Nothing here yet.',
    this.emptyAction,
    this.filteredEmptyText,
    this.filteredEmptyAction,
    this.errorSecondaryAction,
    this.compactList = false,
  });

  final Future<SourceFeedPage> Function(int page) loader;
  final IconData emptyIcon;
  final String emptyText;
  final Widget? emptyAction;
  final String? filteredEmptyText;
  final Widget? filteredEmptyAction;
  final Widget? errorSecondaryAction;
  final bool compactList;

  @override
  State<InfiniteSourceGrid> createState() => _InfiniteSourceGridState();
}

class _InfiniteSourceGridState extends State<InfiniteSourceGrid> {
  final ScrollController _controller = ScrollController();
  final List<SourceEntry> _rawItems = [];
  final List<SourceEntry> _items = [];
  final Set<String> _seenKeys = {};

  bool _initialLoading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _nextPage = 1;
  int _consecutiveEmptyFilteredPages = 0;
  bool _filteredAllByPrefs = false;
  MangaMetadataService? _metadataService;
  CatalogProvider? _catalog;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    _metadataService = MangaMetadataService.instance
      ..addListener(_onFilterContextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPage(1));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
    _controller.dispose();
    super.dispose();
  }

  bool _isVisible(SourceEntry entry, MangaPreferencesStore? prefs) {
    if (prefs == null) return true;
    return isEntryVisible(
      entry,
      hiddenTypes: prefs.hiddenTypes,
      hiddenGenres: prefs.hiddenGenres,
      showNsfw: prefs.showNsfw,
      sourceIsNsfw: _catalog?.isSourceNsfw(entry.sourceId) ?? false,
    );
  }

  void _prefetchUntagged(List<SourceEntry> entries, MangaPreferencesStore? prefs) {
    if (prefs == null ||
        (prefs.hiddenTypes.isEmpty && prefs.hiddenGenres.isEmpty) ||
        _metadataService == null ||
        entries.isEmpty) {
      return;
    }
    final untagged = <SourceEntry>[];
    for (final e in entries) {
      final cached = _metadataService!.getFilterMetadataForEntry(e);
      if (cached != null && (cached.id > 0 || cached.format.isNotEmpty)) {
        if (prefs.hiddenGenres.isNotEmpty &&
            cached.id > 0 &&
            !cached.tagsFetched) {
          untagged.add(e);
        }
        continue;
      }
      if ((prefs.hiddenTypes.isNotEmpty && inferEntryFormat(e) == null) ||
          (prefs.hiddenGenres.isNotEmpty && e.genres.isEmpty)) {
        untagged.add(e);
      }
    }
    if (untagged.isNotEmpty) {
      unawaited(
        _metadataService!.prefetchForPreferences(
          untagged,
          requireTags: prefs.hiddenGenres.isNotEmpty,
          sourceResolver: _catalog?.sourceFor,
        ),
      );
    }
  }

  void _onFilterContextChanged() {
    if (!mounted) return;
    final prefs = _catalog?.mangaPreferences;
    if (prefs == null) return;
    _prefetchUntagged(_rawItems, prefs);
    final nextItems = [
      for (final entry in _rawItems)
        if (_isVisible(entry, prefs)) entry,
    ];
    var changed = nextItems.length != _items.length;
    if (!changed) {
      for (var i = 0; i < nextItems.length; i++) {
        if (nextItems[i].sourceId != _items[i].sourceId ||
            nextItems[i].key != _items[i].key) {
          changed = true;
          break;
        }
      }
    }
    if (changed) {
      setState(() {
        _items
          ..clear()
          ..addAll(nextItems);
        _filteredAllByPrefs = _rawItems.isNotEmpty && _items.isEmpty;
      });
    }
    if (_items.length < 6 &&
        _hasMore &&
        !_loadingMore &&
        !_initialLoading &&
        _error == null) {
      unawaited(_loadPage(_nextPage));
    }
  }

  void _onScroll() {
    // After a failed page, wait for the user's explicit Retry instead of
    // silently re-firing the same request on every scroll tick.
    if (_error != null) return;
    if (!_hasMore || _loadingMore || _initialLoading) return;
    if (_controller.position.extentAfter < 600) {
      _loadPage(_nextPage);
    }
  }

  /// Never show raw SocketException / DioException text to a reader.
  String _friendlyError(Object error) {
    final raw = error.toString();
    if (raw.contains('TimeoutException')) {
      return 'This source took too long to respond. Please retry.';
    }
    if (raw.contains('SocketException') || raw.contains('Connection')) {
      return 'No connection to this source. Please retry.';
    }
    return 'Couldn\'t load titles right now. Please retry.';
  }

  Future<void> _loadPage(int page) async {
    if (_loadingMore) return;
    setState(() {
      _loadingMore = true;
      _error = null;
      if (page == 1) {
        _initialLoading = true;
        _hasMore = true;
        _nextPage = 1;
        _consecutiveEmptyFilteredPages = 0;
        _filteredAllByPrefs = false;
      }
    });
    var shouldTopUp = false;
    try {
      final result = await widget.loader(page);
      if (!mounted) return;
      final prefs = _catalog?.mangaPreferences;
      final activePrefs = prefs != null &&
          (prefs.hiddenTypes.isNotEmpty ||
              prefs.hiddenGenres.isNotEmpty ||
              !prefs.showNsfw);
      final rawBatch = result.rawEntries ?? result.entries;
      _prefetchUntagged(rawBatch, prefs);
      setState(() {
        var addedAny = false;
        for (final entry in rawBatch) {
          final key = '${entry.sourceId}:${entry.key}';
          if (!_seenKeys.add(key)) continue;
          _rawItems.add(entry);
          if (activePrefs && !_isVisible(entry, prefs)) {
            continue;
          }
          _items.add(entry);
          addedAny = true;
        }
        if (addedAny) {
          _consecutiveEmptyFilteredPages = 0;
          _filteredAllByPrefs = false;
        } else if (result.filteredAll ||
            (activePrefs && rawBatch.isNotEmpty)) {
          _consecutiveEmptyFilteredPages++;
          if (_items.isEmpty) _filteredAllByPrefs = true;
        }
        _error = result.error;
        // Keep the failed page number so Retry re-requests the SAME page.
        if (result.error == null) _nextPage = page + 1;
        // The source's signal ends the list; an empty batch ends it unless
        // preferences filtered an entire non-empty page out (capped at 5
        // consecutive empty-filtered pages to avoid infinite loops).
        final hitEmptyCap = _consecutiveEmptyFilteredPages >= 5;
        _hasMore = result.error == null &&
            result.hasMore &&
            (result.entries.isNotEmpty ||
                ((result.filteredAll || (activePrefs && rawBatch.isNotEmpty)) &&
                    !hitEmptyCap));
        shouldTopUp = activePrefs &&
            _error == null &&
            _hasMore &&
            _items.length < 6;
        if (page == 1 || _initialLoading) {
          _initialLoading = shouldTopUp && _items.isEmpty;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _friendlyError(e);
        if (page == 1 || _initialLoading) {
          _initialLoading = false;
          _hasMore = false;
        }
      });
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
    if (shouldTopUp && mounted) {
      unawaited(_loadPage(_nextPage));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    if (_initialLoading) {
      if (widget.compactList) {
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          itemCount: 8,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (_, _) => const Row(
            children: [
              SkeletonCover(width: 56, height: 80, borderRadius: 10),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLine(width: 180, height: 13),
                    SizedBox(height: 8),
                    SkeletonLine(width: 110, height: 11),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final cols = constraints.maxWidth >= 900
              ? 4
              : constraints.maxWidth >= 600
                  ? 3
                  : 2;
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 18,
              crossAxisSpacing: 16,
              childAspectRatio: 0.56,
            ),
            itemCount: 6,
            itemBuilder: (_, _) => const SkeletonCover(height: double.infinity),
          );
        },
      );
    }

    if (_error != null && _items.isEmpty) {
      final bottomInset = MediaQuery.paddingOf(context).bottom + 80;
      return Center(
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset, left: 32, right: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (KomaExpressions.enabled(context)) ...[
                Image.asset(
                  'assets/stickers/disconnected.webp',
                  width: 130,
                  height: 130,
                  fit: BoxFit.contain,
                ),
                const SizedBox(height: 18),
              ],
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall.copyWith(
                  fontSize: KomaText.sizeBody,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _loadPage(1),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Retry'),
                  ),
                  if (widget.errorSecondaryAction != null)
                    widget.errorSecondaryAction!,
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (_items.isEmpty) {
      final bottomInset = MediaQuery.paddingOf(context).bottom + 80;
      final isFilteredByPrefs = _filteredAllByPrefs;
      final displayIcon =
          isFilteredByPrefs ? Icons.tune_rounded : widget.emptyIcon;
      final displayText = isFilteredByPrefs
          ? (widget.filteredEmptyText ??
              'Titles from this source were hidden by your Comic Preferences.')
          : widget.emptyText;
      final displayAction = isFilteredByPrefs
          ? (widget.filteredEmptyAction ?? widget.emptyAction)
          : widget.emptyAction;
      return Center(
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset, left: 32, right: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: context.komaColors.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: context.komaHairline(Colors.white.withValues(alpha: 0.06)),
                  ),
                ),
                child: Center(
                  child: Icon(
                    displayIcon,
                    size: 34,
                    color: colors.primary.withValues(alpha: .85),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                displayText,
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall.copyWith(
                  fontSize: KomaText.sizeBody,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (displayAction != null) ...[
                const SizedBox(height: 16),
                displayAction,
              ],
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      // A fixed 2-column grid wasted half a tablet. Phones stay at 2
      // (unchanged browsing density); wide layouts get 4.
      final crossAxisCount = constraints.maxWidth >= 900
          ? 4
          : constraints.maxWidth >= 600
              ? 3
              : 2;
      final bottomPad = _error != null ? 90.0 : 32.0;
      return Stack(
      children: [
        if (widget.compactList)
          ListView.separated(
            controller: _controller,
            physics: const BouncingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: const ScrollCacheExtent.pixels(600),
            padding: EdgeInsets.fromLTRB(20, 12, 20, bottomPad),
            itemCount: _items.length + (_error == null && _hasMore ? 2 : 0),
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              if (i >= _items.length) {
                return const Row(
                  children: [
                    SkeletonCover(width: 56, height: 80, borderRadius: 10),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonLine(width: 160, height: 13),
                          SizedBox(height: 8),
                          SkeletonLine(width: 96, height: 11),
                        ],
                      ),
                    ),
                  ],
                );
              }
              final entry = _items[i];
              BookmarkProvider? bookmarks;
              try {
                bookmarks = context.watch<BookmarkProvider?>();
              } catch (_) {}
              final src = _catalog?.sourceFor(entry.sourceId);
              final inLibrary = bookmarks != null &&
                  src != null &&
                  bookmarks.isBookmarkedKey(
                    Bookmark.keyFor(prefix: src.keyPrefix, key: entry.key),
                  );
              return Material(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context)
                      .pushNamed('/detail', arguments: entry),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        CoverImage(
                          url: entry.coverUrl,
                          nativeSourceId:
                              mihonNativeSourceIdFrom(entry.sourceId),
                          width: 56,
                          height: 80,
                          borderRadius: 10,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.bodySmallStrong
                                    .copyWith(color: colors.textPrimary),
                              ),
                              if (entry.status != null &&
                                  entry.status!.trim().isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  entry.status!.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.komaText.meta.copyWith(
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                              if (inLibrary) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'In library',
                                  style: context.komaText.meta.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: colors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          )
        else
          GridView.builder(
            controller: _controller,
            physics: const BouncingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: const ScrollCacheExtent.pixels(600),
            padding: EdgeInsets.fromLTRB(20, 16, 20, bottomPad),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: 20,
              crossAxisSpacing: 16,
              childAspectRatio: 0.56,
            ),
            // A failed page must NOT leave permanent shimmer tiles behind.
            itemCount: _items.length + (_error == null && _hasMore ? 2 : 0),
            itemBuilder: (context, i) {
              if (i >= _items.length) {
                return const SkeletonCover(height: double.infinity);
              }
              final entry = _items[i];
              BookmarkProvider? bookmarks;
              try {
                bookmarks = context.watch<BookmarkProvider?>();
              } catch (_) {}
              final src = _catalog?.sourceFor(entry.sourceId);
              final inLibrary = bookmarks != null &&
                  src != null &&
                  bookmarks.isBookmarkedKey(
                    Bookmark.keyFor(
                      prefix: src.keyPrefix,
                      key: entry.key,
                    ),
                  );
              return StaggerIn(
                index: i % 8,
                child: SourceEntryCard(
                  entry: entry,
                  inLibrary: inLibrary,
                  onTap: () =>
                      Navigator.of(context).pushNamed('/detail', arguments: entry),
                ),
              );
            },
          ),
        if (_error != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: _LoadMoreError(
              message: _error!,
              onRetry: () => _loadPage(_nextPage),
            ),
          ),
      ],
      );
    });
  }
}

/// Pinned Retry affordance for a page > 1 failure. Replaces the two
/// permanent skeleton tiles that used to masquerade as "still loading".
class _LoadMoreError extends StatelessWidget {
  const _LoadMoreError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(16),
      color: context.komaColors.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.wifi_off_rounded,
                size: 18, color: AppColors.danger),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.komaText.bodySmall,
              ),
            ),
            TextButton(
              onPressed: onRetry,
              child: Text('Retry',
                  style: context.komaText.label.copyWith(
                      color: context.komaColors.primary)),
            ),
          ],
        ),
      ),
    );
  }
}
