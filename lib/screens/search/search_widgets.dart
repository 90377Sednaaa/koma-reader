part of 'search_screen.dart';

class _SearchModePill extends StatelessWidget {
  const _SearchModePill({
    required this.showFeed,
    required this.onSelect,
  });

  final bool showFeed;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            context,
            key: const ValueKey('search_mode_discover'),
            label: 'Discover',
            active: !showFeed,
            onTap: () => onSelect(false),
          ),
          _segment(
            context,
            key: const ValueKey('search_mode_feed'),
            label: 'Feed',
            active: showFeed,
            onTap: () => onSelect(true),
          ),
        ],
      ),
    );
  }

  Widget _segment(
    BuildContext context, {
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final colors = context.komaColors;
    return Material(
      color: active ? colors.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(15),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Center(
            child: Text(
              label,
              style: context.komaText.label.copyWith(
                fontWeight: FontWeight.w700,
                color: active ? colors.onPrimary : colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Trending extends StatelessWidget {
  const _Trending({required this.items});

  final List<SourceEntry> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    BookmarkProvider? bookmarks;
    CatalogProvider? catalog;
    try {
      bookmarks = context.watch<BookmarkProvider?>();
    } catch (_) {}
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    return GridView.builder(
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.paddingOf(context).bottom + kShellBottomClearance,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 20,
        crossAxisSpacing: 16,
        childAspectRatio: 0.56,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final entry = items[i];
        final src = catalog?.sourceFor(entry.sourceId);
        final inLibrary = bookmarks != null &&
            src != null &&
            bookmarks.isBookmarkedKey(
              Bookmark.keyFor(prefix: src.keyPrefix, key: entry.key),
            );
        final tag = coverHeroTag(
          sourceId: entry.sourceId,
          key: entry.key,
          section: 'search',
        );
        return StaggerIn(
          index: i % 8,
          child: SourceEntryCard(
            entry: entry,
            inLibrary: inLibrary,
            heroTag: tag,
            onTap: () => Navigator.of(context).pushNamed(
              '/detail',
              arguments: DetailArgs(entry: entry, heroTag: tag),
            ),
          ),
        );
      },
    );
  }
}

class _EmptySearch extends StatelessWidget {
  const _EmptySearch({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final message = query.isEmpty
        ? 'Start typing to find your next read'
        : 'No titles matched "$query"';
    final bottomInset = MediaQuery.paddingOf(context).bottom + 80;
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
                  query.isEmpty
                      ? Icons.manage_search_rounded
                      : Icons.search_off_rounded,
                  size: 34,
                  color: context.komaColors.primary.withValues(alpha: 0.85),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.komaText.bodySmall.copyWith(
                fontSize: KomaText.sizeBody,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

