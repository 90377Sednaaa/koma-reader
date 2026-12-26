part of '../detail_screen.dart';

/// Soft fade-in wrapper used when detail sections replace their loading
/// skeletons so transitions feel smooth rather than flashing abruptly.
class _SmoothContentReveal extends StatelessWidget {
  const _SmoothContentReveal({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(opacity: value, child: child),
      child: child,
    );
  }
}

// -----------------------------------------------------------------------------
// Skeletons
// -----------------------------------------------------------------------------

class _SimilarSeriesSkeleton extends StatelessWidget {
  const _SimilarSeriesSkeleton();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 180,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: 4,
        separatorBuilder: (context, index) => const SizedBox(width: 14),
        itemBuilder: (context, index) => const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonCover(
              width: 110,
              height: 150,
              borderRadius: 14,
            ),
            SizedBox(height: 8),
            SkeletonLine(width: 80, height: 10),
          ],
        ),
      ),
    );
  }
}

class _MetaChipsSkeleton extends StatelessWidget {
  const _MetaChipsSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      key: Key('meta_chips_skeleton'),
      padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          SkeletonBox(width: 70, height: 28, borderRadius: 20),
          SkeletonBox(width: 82, height: 28, borderRadius: 20),
          SkeletonBox(width: 65, height: 28, borderRadius: 20),
          SkeletonBox(width: 76, height: 28, borderRadius: 20),
        ],
      ),
    );
  }
}

class _SynopsisSkeleton extends StatelessWidget {
  const _SynopsisSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      key: Key('synopsis_skeleton'),
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLine(width: 80, height: 16),
          SizedBox(height: 10),
          SkeletonLine(height: 12),
          SizedBox(height: 6),
          SkeletonLine(height: 12),
          SizedBox(height: 6),
          SkeletonLine(width: 180, height: 12),
        ],
      ),
    );
  }
}

class _DetailsCardSkeleton extends StatelessWidget {
  const _DetailsCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      key: Key('details_card_skeleton'),
      padding: EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      child: Column(
        children: [
          _DetailRowSkeleton(labelWidth: 50, valueWidth: 120),
          SizedBox(height: 14),
          _DetailRowSkeleton(labelWidth: 70, valueWidth: 90),
        ],
      ),
    );
  }
}

class _DetailRowSkeleton extends StatelessWidget {
  final double labelWidth;
  final double valueWidth;

  const _DetailRowSkeleton({required this.labelWidth, required this.valueWidth});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SkeletonBox(width: 16, height: 16, borderRadius: 4),
        const SizedBox(width: 10),
        SkeletonLine(width: labelWidth, height: 12),
        const Spacer(),
        SkeletonLine(width: valueWidth, height: 12),
      ],
    );
  }
}

class _ChaptersCardSkeleton extends StatelessWidget {
  const _ChaptersCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        children: [
          for (var i = 0; i < 5; i++) ...[
            if (i > 0) const SizedBox(height: 16),
            Row(
              children: [
                const SkeletonBox(width: 28, height: 28, borderRadius: 14),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLine(
                        width: 140.0 - (i % 3) * 20.0,
                        height: 13,
                      ),
                      const SizedBox(height: 6),
                      const SkeletonLine(width: 60, height: 10),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const SkeletonBox(width: 24, height: 24, borderRadius: 12),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
