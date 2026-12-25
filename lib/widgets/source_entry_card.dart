import 'package:material_ui/material_ui.dart';

import '../services/chapter_source.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'cover_hero.dart';
import 'cover_image.dart';
import 'pressable.dart';

/// Cover-first card for a title owned by a chapter source.
class SourceEntryCard extends StatelessWidget {
  const SourceEntryCard({
    super.key,
    required this.entry,
    this.width,
    this.onTap,
    this.onLongPress,
    this.showSourceBadge = false,
    this.inLibrary = false,
    this.heroTag,
  });

  final SourceEntry entry;
  final double? width;
  final VoidCallback? onTap;

  /// Long-press affordance: a quick peek that does not navigate away.
  final VoidCallback? onLongPress;
  final bool showSourceBadge;
  final bool inLibrary;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth =
            width ??
            (constraints.hasBoundedWidth && constraints.maxWidth > 0
                ? constraints.maxWidth
                : 160);
        final coverHeight = cardWidth * 1.45;

        return PressableScale(
          onTap: onTap,
          onLongPress: onLongPress,
          // Repaint isolation: a card's cover fade-in, its press animation or
          // the entrance stagger used to repaint the WHOLE grid/rail, not
          // just the card. The boundary keeps that work inside one layer.
          child: RepaintBoundary(
            child: SizedBox(
              width: cardWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      CoverHero(
                        tag: heroTag ??
                            coverHeroTag(
                                sourceId: entry.sourceId, key: entry.key),
                        borderRadius: 16,
                        child: Stack(
                          children: [
                            CoverImage(
                              url: entry.coverUrl,
                              nativeSourceId:
                                  mihonNativeSourceIdFrom(entry.sourceId),
                              width: cardWidth,
                              height: coverHeight,
                              borderRadius: 16,
                            ),
                            if (inLibrary)
                              Positioned.fill(
                                child: ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.40),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (inLibrary)
                        Positioned(
                          key: const ValueKey('source_entry_in_library_badge'),
                          bottom: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: context.komaColors.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'In library',
                              style: context.komaText.eyebrow.copyWith(
                                letterSpacing: 0.2,
                                color: context.komaColors.onPrimary,
                              ),
                            ),
                          ),
                        ),
                      if (showSourceBadge)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.18),
                              ),
                            ),
                            child: Text(
                              entry.sourceId.toUpperCase(),
                              style: context.komaText.eyebrow.copyWith(
                                letterSpacing: 0.4,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.bodySmallStrong.copyWith(
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
