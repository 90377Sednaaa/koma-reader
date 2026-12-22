import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/bookmark.dart';
import '../models/detail_args.dart';
import '../providers/bookmark_provider.dart';
import '../providers/catalog_provider.dart';
import '../services/chapter_source.dart';
import 'cover_hero.dart';
import 'source_entry_card.dart';
import 'source_entry_quick_peek.dart';
import 'stagger_in.dart';

/// Horizontal rail of [SourceEntryCard]s used by Home's secondary rails
/// and the detail screen's Similar Series carousel. Cards are [cardWidth]
/// wide inside a [height]-tall scrollable row; [staggered] adds the
/// entrance animation Home uses. An empty list renders a zero-height box
/// so the surrounding layout collapses cleanly.
class SourceEntryRail extends StatelessWidget {
  const SourceEntryRail({
    super.key,
    required this.entries,
    this.cardWidth = 132,
    this.height = 260,
    this.staggered = false,
    this.enableHero = true,
    this.section,
    this.heroRegistry,
  });

  final List<SourceEntry> entries;
  final double cardWidth;
  final double height;
  final bool staggered;
  final bool enableHero;

  /// Scopes Hero cover tags to this rail (e.g. 'home-recommended', 'home-latest'),
  /// preventing collisions when the same title appears in multiple rails.
  final String? section;

  /// Legacy registry for backward-compatibility with tests; ignored when [section] is provided.
  final Set<String>? heroRegistry;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox(height: 0);
    BookmarkProvider? bookmarks;
    CatalogProvider? catalog;
    try {
      bookmarks = context.watch<BookmarkProvider?>();
    } catch (_) {}
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        scrollCacheExtent: const ScrollCacheExtent.pixels(500),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final entry = entries[i];
          final src = catalog?.sourceFor(entry.sourceId);
          final inLibrary = bookmarks != null &&
              src != null &&
              bookmarks.isBookmarkedKey(
                Bookmark.keyFor(prefix: src.keyPrefix, key: entry.key),
              );
          String heroTag = '';
          if (enableHero) {
            heroTag = coverHeroTag(
              sourceId: entry.sourceId,
              key: entry.key,
              section: section,
            );
          }
          final card = SourceEntryCard(
            entry: entry,
            width: cardWidth,
            inLibrary: inLibrary,
            heroTag: heroTag,
            onTap: () => Navigator.of(context).pushNamed(
              '/detail',
              arguments: DetailArgs(entry: entry, heroTag: heroTag),
            ),
            onLongPress: () => showSourceEntryQuickPeek(
              context,
              entry: entry,
              heroTag: heroTag,
            ),
          );
          return staggered
              ? StaggerIn(index: i, railRise: true, child: card)
              : card;
        },
      ),
    );
  }
}
