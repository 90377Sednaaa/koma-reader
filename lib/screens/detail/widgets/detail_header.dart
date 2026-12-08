part of '../detail_screen.dart';

/// Cover, headline, score and genre chips.
class _TitleBlock extends StatelessWidget {
  const _TitleBlock({
    required this.manga,
    this.heroTag,
    this.activeSourceName = '',
  });

  final Manga manga;
  final String? heroTag;
  final String activeSourceName;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            key: const ValueKey('detail_cover_tap'),
            onTap: manga.coverUrl.trim().isEmpty
                ? null
                : () => showCoverViewer(
                      context,
                      coverUrl: manga.coverUrl,
                      title: manga.displayTitle,
                    ),
            child: CoverHero(
              tag: heroTag ?? '',
              borderRadius: 18,
              child: CoverImage(
                url: manga.coverUrl,
                width: 128,
                height: 186,
                borderRadius: 18,
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Full title, never truncated with "...": long titles
                // shrink via LayoutBuilder so they still fit the row's
                // height and remain readable without overflow. This is a FIT
                // ladder, not a role: the rungs are chosen by character count
                // (23/21/20/18/16px), which is why it does not read from
                // [KomaText] - a shorter title simply keeps a larger size.
                LayoutBuilder(
                  builder: (context, constraints) {
                    final title = manga.displayTitle;
                    double fontSize = 23;
                    if (title.length > 70) {
                      fontSize = 16;
                    } else if (title.length > 50) {
                      fontSize = 18;
                    } else if (title.length > 35) {
                      fontSize = 20;
                    } else if (title.length > 25) {
                      fontSize = 21;
                    }
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPress: () {
                        Clipboard.setData(ClipboardData(text: title));
                        unawaited(HapticFeedback.mediumImpact());
                        showKomaToast(
                          context,
                          message: 'Copied "$title" to clipboard',
                          icon: Icons.copy_rounded,
                        );
                      },
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: fontSize,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                          letterSpacing: -0.4,
                          color: Colors.white,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                if (manga.score > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded,
                            size: 14, color: Color(0xFFFFC94D)),
                        const SizedBox(width: 4),
                        Text(
                          manga.score.toStringAsFixed(2),
                          style: context.komaText.label.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  [
                    if (manga.status != null && manga.status!.trim().isNotEmpty)
                      manga.status!.trim(),
                    if (activeSourceName.isNotEmpty) activeSourceName,
                    if (manga.volumes != null && manga.volumes! > 0)
                      '${manga.volumes} vol.',
                  ].join('  •  '),
                  style: context.komaText.meta.copyWith(color: Colors.white),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaChips extends StatelessWidget {
  const _MetaChips({required this.manga});

  final Manga manga;

  @override
  Widget build(BuildContext context) {
    if (manga.genres.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: SingleChildScrollView(
        key: const ValueKey('detail_genre_chips_scroll'),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            for (var i = 0; i < manga.genres.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: context.komaColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                ),
                child: Text(
                  manga.genres[i],
                  maxLines: 1,
                  softWrap: false,
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BookmarkButton extends StatelessWidget {
  /// Legacy Manga-mode identity (Jikan record or Saved fallback).
  const _BookmarkButton.mangaMode({required this.manga})
      : bookmarkKey = null,
        sourceId = null,
        sourceKey = null,
        entryTitle = null,
        entryCoverUrl = null,
        malId = null;

  /// Source-entry identity: toggles under the active source's scoped key.
  const _BookmarkButton.entryMode({
    required this.bookmarkKey,
    required this.sourceId,
    required this.sourceKey,
    required this.entryTitle,
    required this.entryCoverUrl,
    required this.malId,
  })  : manga = null;

  final Manga? manga;
  final String? bookmarkKey;
  final String? sourceId;
  final String? sourceKey;
  final String? entryTitle;
  final String? entryCoverUrl;
  final int? malId;

  @override
  Widget build(BuildContext context) {
    final saved = context.select<BookmarkProvider, bool>(
      (b) => manga != null
          ? b.isBookmarked(malId: manga!.id)
          : b.isBookmarkedKey(bookmarkKey!),
    );

    return PressableScale(
      onTap: () async {
        unawaited(HapticFeedback.mediumImpact());
        final bookmarks = context.read<BookmarkProvider>();
        try {
          if (manga != null) {
            await bookmarks.toggle(manga!);
          } else {
            // Awaited so a fast second tap lands after the optimistic flip
            // instead of racing the same stale snapshot.
            await bookmarks.toggleEntry(
              key: bookmarkKey!,
              sourceId: sourceId!,
              sourceKey: sourceKey!,
              title: entryTitle!,
              coverUrl: entryCoverUrl!,
              malId: malId ?? 0,
            );
          }
          if (!context.mounted) return;
          showKomaToast(
            context,
            message: saved ? 'Removed from your library' : 'Saved to your library',
            icon: saved ? Icons.bookmark_remove_rounded : Icons.bookmark_added_rounded,
          );
        } catch (_) {
          if (!context.mounted) return;
          // Surface sync failures instead of failing silently (e.g. rules
          // not deployed yet).
          showKomaToast(
            context,
            message: 'Could not update saved titles - check your connection',
            icon: Icons.error_outline_rounded,
            isError: true,
          );
        }
      },
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.85, end: 1),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            builder: (_, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Icon(
              saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              size: 22,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Hardware-accelerated frosted glass backdrop rendering the manga cover
/// blurred behind the header area, smoothly dissolving into the page background.
class _GlassCoverBackdrop extends StatelessWidget {
  const _GlassCoverBackdrop({
    required this.coverUrl,
    required this.height,
  });

  final String coverUrl;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    if (coverUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return RepaintBoundary(
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Scaled and blurred cover image
            ClipRect(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                child: Transform.scale(
                  scale: 1.15,
                  child: CoverImage(
                    url: coverUrl,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: height,
                    borderRadius: 0,
                  ),
                ),
              ),
            ),
            // Frosted dark tint scrim with smooth bottom dissolve
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    colors.background.withValues(alpha: 0.32),
                    colors.background.withValues(alpha: 0.74),
                    colors.background,
                  ],
                  stops: const [0.0, 0.65, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
