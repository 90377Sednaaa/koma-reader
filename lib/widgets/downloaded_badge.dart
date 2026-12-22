import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/download_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';

/// Joined Mihon-style squircle `[Downloaded | Unread]` count badge for Library
/// grid covers and list rows.
///
/// Left half renders the downloaded chapter count on [KomaColors.secondary]
/// (with luminance-derived [KomaColors.onSecondary] ink); right half renders
/// the unread chapter count on [KomaColors.primary] (with [KomaColors.onPrimary]
/// ink). Collapses cleanly into a single squircle when only one side is shown.
class LibraryCountBadges extends StatelessWidget {
  const LibraryCountBadges({
    super.key,
    required this.bookmarkKey,
    required this.unreadCount,
    this.showDownloaded = true,
    this.showUnread = true,
    this.selectionMode = false,
    this.onCover = false,
  });

  final String bookmarkKey;
  final int unreadCount;
  final bool showDownloaded;
  final bool showUnread;
  final bool selectionMode;

  /// Adds subtle elevation shadow when resting directly on top of cover art.
  final bool onCover;

  @override
  Widget build(BuildContext context) {
    if (selectionMode) return const SizedBox.shrink();

    final downloadedCount = showDownloaded
        ? context.select<DownloadService?, int>(
            (s) => s?.store.chapterCount(bookmarkKey) ?? 0,
          )
        : 0;
    final hasDownloaded = showDownloaded && downloadedCount > 0;
    final hasUnread = showUnread && unreadCount > 0;

    if (!hasDownloaded && !hasUnread) return const SizedBox.shrink();

    final colors = context.komaColors;
    final unreadLabel = unreadCount > 99 ? '99+' : '$unreadCount';
    final downloadedLabel = '$downloadedCount';

    return DecoratedBox(
      key: ValueKey('library-count-badge-$bookmarkKey'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        boxShadow: onCover
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasDownloaded)
              Container(
                key: ValueKey('library-dl-badge-$bookmarkKey'),
                color: colors.secondary,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                constraints: const BoxConstraints(minWidth: 20),
                child: Text(
                  downloadedLabel,
                  textAlign: TextAlign.center,
                  style: context.komaText.badge.copyWith(
                    color: colors.onSecondary,
                    height: 1.05,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            if (hasUnread)
              Container(
                key: ValueKey('library-unread-badge-$bookmarkKey'),
                color: colors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                constraints: const BoxConstraints(minWidth: 20),
                child: Text(
                  unreadLabel,
                  textAlign: TextAlign.center,
                  style: context.komaText.badge.copyWith(
                    color: colors.onPrimary,
                    height: 1.05,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Pill badge indicating on-device downloaded chapters for a bookmark card.
class DownloadedBadge extends StatelessWidget {
  const DownloadedBadge({
    super.key,
    required this.bookmarkKey,
    this.selectionMode = false,
  });

  final String bookmarkKey;
  final bool selectionMode;

  @override
  Widget build(BuildContext context) {
    if (selectionMode) return const SizedBox.shrink();

    final count = context.select<DownloadService?, int>(
      (s) => s?.store.chapterCount(bookmarkKey) ?? 0,
    );
    if (count <= 0) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: context.komaHairline(const Color(0x2AFFFFFF)),
          width: 0.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.download_done_rounded,
            size: 11.5,
            color: context.komaColors.primary,
          ),
          if (count > 1) ...[
            const SizedBox(width: 3),
            Text(
              '$count ch',
              style: const TextStyle(
                color: Colors.white,
                fontSize: KomaText.sizeEyebrow,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
