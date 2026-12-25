part of 'search_screen.dart';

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
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 900
            ? 4
            : constraints.maxWidth >= 600
                ? 3
                : 2;
        return GridView.builder(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.paddingOf(context).bottom + kShellBottomClearance,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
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
      },
    );
  }
}

class _DiscoverActionPill extends StatelessWidget {
  const _DiscoverActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final KomaColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? colors.primary.withValues(alpha: 0.22)
        : Colors.transparent;
    final border = selected
        ? colors.primary.withValues(alpha: 0.55)
        : context.komaHairline(Colors.white.withValues(alpha: 0.22));
    final fg = selected ? colors.textPrimary : colors.textMuted;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 8),
              Text(
                label,
                maxLines: 1,
                style: context.komaText.label.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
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

