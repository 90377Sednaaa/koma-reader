import 'package:material_ui/material_ui.dart';

import '../../services/koma_expressions.dart';
import '../../theme/app_theme.dart';
import '../../widgets/pressable.dart';
import 'edge_slots.dart';

/// Returns the number of whole chapters missing between [fromNumber] and
/// [toNumber] (Mihon-style `calculateChapterGap`).
///
/// For example: Ch. 12 -> Ch. 13 is `0`, Ch. 12.5 -> Ch. 13 is `0`,
/// Ch. 12 -> Ch. 14 is `1`, and Ch. 12 -> Ch. 15 is `2`.
int missingChaptersBetween(double? fromNumber, double? toNumber) {
  if (fromNumber == null || toNumber == null) return 0;
  if (fromNumber <= 0 || toNumber <= 0) return 0;
  final higher = fromNumber > toNumber ? fromNumber : toNumber;
  final lower = fromNumber > toNumber ? toNumber : fromNumber;
  final gap = higher.floor() - lower.floor() - 1;
  return gap > 0 ? gap : 0;
}

/// Full-bleed transition surface rendered in the virtual slots at either
/// end of a chapter (Mihon-style two-phase transitions).
///
/// Compositions are direction-neutral, pure black, unboxed, and use
/// specialized reader mascot artwork without any expensive blur filters
/// to ensure 60/120 FPS fluid swiping.
class EdgeTransition extends StatelessWidget {
  const EdgeTransition({
    super.key,
    required this.slot,
    required this.onBackToDetails,
    this.chapterLabel,
    this.seriesTitle,
    this.coverUrl,
    this.deadEndHeading = 'NO MORE CHAPTERS',
    this.deadEndActionKey,
    this.missingChapterCount = 0,
  });

  /// Which transition this surface renders.
  final EdgeSlot slot;

  /// Flush-and-pop exit used by dead-end tiles (same path as the back
  /// button / system gesture through the reader's PopScope).
  final VoidCallback onBackToDetails;

  /// Label of the chapter just finished.
  final String? chapterLabel;

  /// Title of the manga series currently being read.
  final String? seriesTitle;

  /// URL of the manga cover art (kept for interface compatibility).
  final String? coverUrl;

  /// Headline for dead-end tiles; callers pick the wording per side
  /// ('NO MORE CHAPTERS' forward, 'START OF BOOK' backward).
  final String deadEndHeading;

  /// Where the dead-end pill rendered, so the reader's tap catcher can
  /// route taps on it.
  final GlobalKey? deadEndActionKey;

  /// Number of whole chapters missing between the current and adjacent chapter.
  final int missingChapterCount;

  Widget _buildMissingChapterNotice() {
    if (missingChapterCount <= 0) return const SizedBox.shrink();
    final label = missingChapterCount == 1
        ? 'Missing 1 chapter'
        : 'Missing $missingChapterCount chapters';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: AppColors.danger,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget content = switch (slot.kind) {
      EdgeSlotKind.finishedInfo => _buildFinishedInfo(context),
      EdgeSlotKind.prevInfo => _buildPrevInfo(context),
      EdgeSlotKind.deadEnd => _buildDeadEnd(context),
      EdgeSlotKind.nextChapterPreview ||
      EdgeSlotKind.prevChapterPreview ||
      EdgeSlotKind.page =>
        const ColoredBox(color: Colors.black),
    };
    return RepaintBoundary(child: content);
  }

  Widget _buildMascot(BuildContext context, String assetPath) {
    if (!KomaExpressions.enabled(context)) {
      return const SizedBox.shrink();
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (160 * dpr).round().clamp(160, 640);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Image.asset(
        assetPath,
        key: const Key('koma_expression_mascot'),
        width: 160,
        height: 160,
        cacheWidth: cachePx,
        cacheHeight: cachePx,
        gaplessPlayback: true,
        fit: BoxFit.contain,
      ),
    );
  }

  Widget _buildFinishedInfo(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      alignment: Alignment.center,
      child: Column(
        children: [
          const Spacer(),
          _buildMascot(context, KomaExpressions.finishedChapterAsset),
          Text(
            'FINISHED',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 2.2,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 8),
          if (chapterLabel != null && chapterLabel!.isNotEmpty)
            Text(
              chapterLabel!,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: -0.2,
              ),
            ),
          if (slot.neighborLabel != null) ...[
            const SizedBox(height: 12),
            Text(
              'Next: ${slot.neighborLabel}',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
            ),
          ],
          _buildMissingChapterNotice(),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildPrevInfo(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      alignment: Alignment.center,
      child: Column(
        children: [
          const Spacer(),
          _buildMascot(context, KomaExpressions.previousChapterAsset),
          Text(
            'PREVIOUS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 2.2,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 8),
          if (slot.neighborLabel != null)
            Text(
              slot.neighborLabel!,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: -0.2,
              ),
            ),
          if (chapterLabel != null && chapterLabel!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Current: $chapterLabel',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
            ),
          ],
          _buildMissingChapterNotice(),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildDeadEnd(BuildContext context) {
    final colors = context.komaColors;
    final isBackward = deadEndHeading.toUpperCase().contains('START');
    final heading = isBackward ? 'START OF BOOK' : deadEndHeading;
    final mascotAsset = isBackward
        ? KomaExpressions.backwardDeadEndAsset
        : KomaExpressions.forwardDeadEndAsset;

    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      alignment: Alignment.center,
      child: Column(
        children: [
          const Spacer(),
          _buildMascot(context, mascotAsset),
          Text(
            heading,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 2.2,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 10),
          if (seriesTitle != null && seriesTitle!.isNotEmpty) ...[
            Text(
              seriesTitle!,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            chapterLabel != null && !isBackward
                ? 'Completed $chapterLabel'
                : (isBackward
                    ? 'You are at the beginning'
                    : 'No more chapters available'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Colors.white60,
            ),
          ),
          const SizedBox(height: 28),
          KeyedSubtree(
            key: deadEndActionKey,
            child: PressableScale(
              onTap: onBackToDetails,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 26, vertical: 12),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_rounded,
                      size: 16,
                      color: Theme.of(context).colorScheme.onPrimary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Back to Details',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }
}
