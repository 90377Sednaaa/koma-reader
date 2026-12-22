import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/feed_config_store.dart';
import '../../services/saved_search_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/pressable.dart';
import '../../widgets/shell_metrics.dart';
import '../../widgets/source_entry_card.dart';
import '../../widgets/source_logo.dart';
import 'unified_feed_controller.dart';

/// Opens the reorderable Manage Feeds modal sheet for configuring up to
/// [FeedConfigStore.maxFeeds] pinned multi-source Feed rails.
Future<void> showManageFeedsSheet({
  required BuildContext context,
  required FeedConfigStore feedConfig,
  required SavedSearchStore savedSearches,
  required List<ChapterSource> sources,
  required VoidCallback onChanged,
}) {
  return showKomaSheetModal<void>(
    context: context,
    builder: (_) => _ManageFeedsSheet(
      feedConfig: feedConfig,
      savedSearches: savedSearches,
      sources: sources,
      onChanged: onChanged,
    ),
  );
}

/// Multi-source reorderable Feed surface inside Search (`Discover | Feed`).
///
/// Renders up to 20 pinned Popular, Latest, or Saved Search rails with SWR
/// snapshot hydration, calm skeleton loading, and inline retry.
class UnifiedFeedView extends StatefulWidget {
  const UnifiedFeedView({
    super.key,
    required this.controller,
    required this.sources,
    required this.onOpenRail,
  });

  final UnifiedFeedController controller;
  final List<ChapterSource> sources;

  /// Called when the user taps "See all" on a rail, switching back to Discover
  /// scoped to that source (and applying the saved search when applicable).
  final void Function(FeedEntryConfig config) onOpenRail;

  @override
  State<UnifiedFeedView> createState() => _UnifiedFeedViewState();
}

class _UnifiedFeedViewState extends State<UnifiedFeedView> {
  static const double _cardWidth = 118;
  static const double _railHeight = 232;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.refresh(widget.sources));
  }

  Future<void> _openManageSheet() => showManageFeedsSheet(
        context: context,
        feedConfig: widget.controller.feedConfig,
        savedSearches: widget.controller.savedSearches,
        sources: widget.sources,
        onChanged: () {
          unawaited(widget.controller.refresh(widget.sources, force: true));
        },
      );

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final bottomInset = MediaQuery.paddingOf(context).bottom + kShellBottomClearance;
    final sourceById = {for (final s in widget.sources) s.id: s};

    BookmarkProvider? bookmarks;
    try {
      bookmarks = context.watch<BookmarkProvider?>();
    } catch (_) {}

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.feedConfig,
      ]),
      builder: (context, _) {
        final rails = widget.controller.rails;

        if (rails.isEmpty) {
          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(32, 24, 32, bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Icon(
                      Icons.dynamic_feed_rounded,
                      size: 30,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Your reading feed',
                    textAlign: TextAlign.center,
                    style: context.komaText.title.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Pin Popular, Latest, or saved searches from up to ${FeedConfigStore.maxFeeds} sources in one calm stream.',
                    textAlign: TextAlign.center,
                    style: context.komaText.bodySmall.copyWith(
                      color: colors.textMuted,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const ValueKey('feed_add_first_button'),
                    onPressed: _openManageSheet,
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      minimumSize: const Size(168, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('Add first feed'),
                  ),
                ],
              ),
            ),
          );
        }

        return RefreshIndicator(
          color: colors.primary,
          backgroundColor: colors.surface,
          onRefresh: () => widget.controller.refresh(widget.sources, force: true),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: EdgeInsets.only(bottom: bottomInset),
            itemCount: rails.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 16, 8),
                  child: Row(
                    children: [
                      Text(
                        '${rails.length} of ${FeedConfigStore.maxFeeds} feeds',
                        style: context.komaText.label.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                      const Spacer(),
                      Material(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('feed_manage_button'),
                          onTap: _openManageSheet,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 36),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: context.komaHairline(
                                  Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.tune_rounded,
                                  size: 16,
                                  color: colors.textPrimary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Manage',
                                  style: context.komaText.label.copyWith(
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              final rail = rails[index - 1];
              final source = sourceById[rail.config.sourceId];
              final sourceName = source?.name ?? rail.config.sourceId;
              return FeedRailSection(
                key: ValueKey('feed-rail-${rail.config.id}'),
                rail: rail,
                sourceName: sourceName,
                source: source,
                bookmarks: bookmarks,
                cardWidth: _cardWidth,
                railHeight: _railHeight,
                onSeeAll: () => widget.onOpenRail(rail.config),
                onRetry: () => unawaited(
                  widget.controller.retryFeed(rail.config.id, widget.sources),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class FeedRailSection extends StatelessWidget {
  const FeedRailSection({
    super.key,
    required this.rail,
    required this.sourceName,
    required this.source,
    required this.bookmarks,
    this.cardWidth = 118,
    this.railHeight = 232,
    required this.onSeeAll,
    required this.onRetry,
  });

  final FeedRailState rail;
  final String sourceName;
  final ChapterSource? source;
  final BookmarkProvider? bookmarks;
  final double cardWidth;
  final double railHeight;
  final VoidCallback onSeeAll;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Semantics(
              button: true,
              label: '$sourceName ${rail.config.label}, See all',
              child: PressableScale(
                onTap: onSeeAll,
                pressedScale: 0.98,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            SourceLogo(
                              sourceId: rail.config.sourceId,
                              size: 24,
                              borderRadius: 7,
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                sourceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.title,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceHigh,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                rail.config.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.meta.copyWith(
                                  color: colors.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'See all',
                        style: context.komaText.label.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (rail.entries.isNotEmpty)
            SizedBox(
              height: railHeight,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: rail.entries.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) {
                  final entry = rail.entries[i];
                  final inLibrary = bookmarks != null &&
                      source != null &&
                      bookmarks!.isBookmarkedKey(
                        Bookmark.keyFor(
                          prefix: source!.keyPrefix,
                          key: entry.key,
                        ),
                      );
                  final tag = coverHeroTag(
                    sourceId: entry.sourceId,
                    key: entry.key,
                    section: 'feed-${rail.config.id}',
                  );
                  return SourceEntryCard(
                    entry: entry,
                    width: cardWidth,
                    inLibrary: inLibrary,
                    heroTag: tag,
                    onTap: () => Navigator.of(context).pushNamed(
                      '/detail',
                      arguments: DetailArgs(entry: entry, heroTag: tag),
                    ),
                  );
                },
              ),
            )
          else if (rail.isLoading)
            SizedBox(
              height: railHeight,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: 4,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, _) => _SkeletonCard(width: cardWidth),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      rail.error != null
                          ? Icons.error_outline_rounded
                          : Icons.inbox_outlined,
                      size: 18,
                      color: colors.textMuted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        rail.error ?? 'No titles returned for this feed.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.bodySmall.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: onRetry,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 40),
                        foregroundColor: colors.textPrimary,
                      ),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final coverHeight = width * 1.45;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: width,
            height: coverHeight,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: width * 0.85,
            height: 11,
            decoration: BoxDecoration(
              color: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            width: width * 0.55,
            height: 11,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }
}

class _ManageFeedsSheet extends StatefulWidget {
  const _ManageFeedsSheet({
    required this.feedConfig,
    required this.savedSearches,
    required this.sources,
    required this.onChanged,
  });

  final FeedConfigStore feedConfig;
  final SavedSearchStore savedSearches;
  final List<ChapterSource> sources;
  final VoidCallback onChanged;

  @override
  State<_ManageFeedsSheet> createState() => _ManageFeedsSheetState();
}

class _ManageFeedsSheetState extends State<_ManageFeedsSheet> {
  bool _adding = false;
  ChapterSource? _selectedSource;
  bool _dirty = false;

  @override
  void dispose() {
    if (_dirty) {
      widget.onChanged();
    }
    super.dispose();
  }

  Future<void> _addFeed({
    required ChapterSource source,
    required FeedKind kind,
    required String label,
    String? savedSearchId,
  }) async {
    final id =
        '${source.id}:${kind.name}:${savedSearchId ?? 'default'}:${DateTime.now().microsecondsSinceEpoch}';
    final added = await widget.feedConfig.add(
      FeedEntryConfig(
        id: id,
        sourceId: source.id,
        kind: kind,
        savedSearchId: savedSearchId,
        label: label,
      ),
    );
    if (!mounted) return;
    if (added) {
      _dirty = true;
      setState(() {
        _adding = false;
        _selectedSource = null;
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.feedConfig.canAdd
                ? 'That feed is already pinned.'
                : 'Feed limit reached (${FeedConfigStore.maxFeeds} max).',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.07));
    final sourceById = {for (final s in widget.sources) s.id: s};

    return KomaGlassSheet(
      title: _adding
          ? (_selectedSource == null ? 'Choose source' : _selectedSource!.name)
          : 'Manage feeds',
      maxHeight: MediaQuery.sizeOf(context).height * 0.84,
      trailingAction: _adding
          ? TextButton(
              onPressed: () => setState(() {
                if (_selectedSource != null) {
                  _selectedSource = null;
                } else {
                  _adding = false;
                }
              }),
              child: const Text('Back'),
            )
          : null,
      footer: _adding
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: ListenableBuilder(
                listenable: widget.feedConfig,
                builder: (context, _) {
                  final canAdd =
                      widget.feedConfig.canAdd && widget.sources.isNotEmpty;
                  return SizedBox(
                    width: double.infinity,
                    child: PressableScale(
                      onTap: canAdd
                          ? () => setState(() => _adding = true)
                          : null,
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: canAdd ? colors.primary : colors.surfaceHigh,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          widget.feedConfig.canAdd
                              ? 'Add feed'
                              : 'Limit reached (${FeedConfigStore.maxFeeds}/${FeedConfigStore.maxFeeds})',
                          style: context.komaText.button.copyWith(
                            color: canAdd ? colors.onPrimary : colors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
      child: _adding
          ? (_selectedSource == null
              ? _buildSourcePicker(context, dividerColor)
              : _buildKindPicker(context, _selectedSource!, dividerColor))
          : _buildFeedList(context, sourceById, dividerColor),
    );
  }

  Widget _buildFeedList(
    BuildContext context,
    Map<String, ChapterSource> sourceById,
    Color dividerColor,
  ) {
    final colors = context.komaColors;
    return ListenableBuilder(
      listenable: widget.feedConfig,
      builder: (context, _) {
        final items = widget.feedConfig.items;
        if (items.isEmpty) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Text(
              'No feeds pinned yet. Tap Add feed to pick a source.',
              style: context.komaText.bodySmall.copyWith(
                color: colors.textMuted,
              ),
            ),
          );
        }
        return Flexible(
          child: ReorderableListView.builder(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            itemCount: items.length,
            onReorderItem: (oldIndex, newIndex) {
              _dirty = true;
              unawaited(
                widget.feedConfig.reorder(
                  oldIndex,
                  newIndex,
                  adjustIndex: false,
                ),
              );
            },
            itemBuilder: (context, index) {
              final item = items[index];
              final sourceName =
                  sourceById[item.sourceId]?.name ?? item.sourceId;
              return Material(
                key: ValueKey('manage-feed-${item.id}'),
                color: Colors.transparent,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
                      leading: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: SizedBox(
                              width: 36,
                              height: 48,
                              child: Icon(
                                Icons.drag_handle_rounded,
                                size: 20,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          SourceLogo(
                            sourceId: item.sourceId,
                            size: 30,
                            borderRadius: 8,
                          ),
                        ],
                      ),
                      title: Text(
                        sourceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.body.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                      trailing: IconButton(
                        tooltip: 'Remove feed',
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: colors.textMuted,
                        ),
                        onPressed: () {
                          _dirty = true;
                          unawaited(widget.feedConfig.remove(item.id));
                        },
                      ),
                    ),
                    if (index < items.length - 1)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 68,
                        endIndent: 20,
                        color: dividerColor,
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSourcePicker(BuildContext context, Color dividerColor) {
    final colors = context.komaColors;
    if (widget.sources.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Text(
          'Install an extension or add local manga to pin feeds.',
          style: context.komaText.bodySmall.copyWith(color: colors.textMuted),
        ),
      );
    }
    return Flexible(
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 16,
        ),
        itemCount: widget.sources.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          thickness: 1,
          indent: 64,
          endIndent: 20,
          color: dividerColor,
        ),
        itemBuilder: (context, index) {
          final source = widget.sources[index];
          final savedCount = widget.savedSearches.forSource(source.id).length;
          return Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 2,
              ),
              leading: SourceLogo(
                sourceId: source.id,
                size: 32,
                borderRadius: 9,
              ),
              title: Text(
                source.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.komaText.body.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: savedCount > 0
                  ? Text(
                      '$savedCount saved ${savedCount == 1 ? 'search' : 'searches'}',
                      style: context.komaText.meta.copyWith(
                        color: colors.textMuted,
                      ),
                    )
                  : null,
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.textMuted,
              ),
              onTap: () => setState(() => _selectedSource = source),
            ),
          );
        },
      ),
    );
  }

  Widget _buildKindPicker(
    BuildContext context,
    ChapterSource source,
    Color dividerColor,
  ) {
    final colors = context.komaColors;
    final saved = widget.savedSearches.forSource(source.id);
    return Flexible(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 16,
        ),
        children: [
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: Icon(Icons.trending_up_rounded, color: colors.textMuted),
              title: const Text('Popular'),
              subtitle: Text(
                'Top ranked titles from ${source.name}',
                style: context.komaText.meta.copyWith(color: colors.textMuted),
              ),
              onTap: () => unawaited(
                _addFeed(
                  source: source,
                  kind: FeedKind.popular,
                  label: 'Popular',
                ),
              ),
            ),
          ),
          Divider(height: 1, indent: 60, endIndent: 20, color: dividerColor),
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: Icon(Icons.schedule_rounded, color: colors.textMuted),
              title: const Text('Latest'),
              subtitle: Text(
                'Recently updated chapters on ${source.name}',
                style: context.komaText.meta.copyWith(color: colors.textMuted),
              ),
              onTap: () => unawaited(
                _addFeed(
                  source: source,
                  kind: FeedKind.latest,
                  label: 'Latest',
                ),
              ),
            ),
          ),
          if (saved.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text(
                'Saved searches',
                style: context.komaText.label.copyWith(
                  color: colors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final item in saved) ...[
              Material(
                color: Colors.transparent,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  leading: Icon(
                    Icons.bookmark_border_rounded,
                    color: colors.textMuted,
                  ),
                  title: Text(item.name),
                  subtitle: item.query.isNotEmpty
                      ? Text(
                          '"${item.query}"',
                          style: context.komaText.meta.copyWith(
                            color: colors.textMuted,
                          ),
                        )
                      : null,
                  onTap: () => unawaited(
                    _addFeed(
                      source: source,
                      kind: FeedKind.savedSearch,
                      savedSearchId: item.id,
                      label: item.name,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
