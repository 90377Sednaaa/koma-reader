part of 'search_screen.dart';


/// A source's filter block.
///
/// The header is a control: it folds the body away and shows how many
/// filters of that source are set, so the sheet reads as an overview
/// instead of a wall of chips.
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.sourceId,
    required this.title,
    required this.subtitle,
    required this.childBuilder,
    this.expanded = true,
    this.activeCount = 0,
    this.countRevision,
    this.countOf,
    this.onToggle,
  });
  final String sourceId;
  final String title;
  final String subtitle;
  final WidgetBuilder childBuilder;

  /// Whether the filter body is showing.
  final bool expanded;

  /// How many filters of this source are set, at build time.
  final int activeCount;

  /// Live count subscription.
  ///
  /// Chip groups edit the sheet's model without a sheet-wide `setState` (that
  /// rebuild was the jank), so the header listens to the sheet's revision
  /// notifier and recomputes its own label instead.
  final ValueListenable<int>? countRevision;
  final int Function()? countOf;

  /// Folds the body away (null keeps the card fixed open).
  final VoidCallback? onToggle;

  Widget _countLabel(BuildContext context, int count) {
    if (count <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Text(
        '$count active',
        style: KomaText.meta.copyWith(
          fontWeight: FontWeight.w700,
          color: context.komaColors.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final header = Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: colors.surfaceHigh,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: SourceLogo(
              sourceId: sourceId,
              size: 36,
              borderRadius: 9,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: context.komaText.bodySmallStrong.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 1),
              Text(subtitle, style: context.komaText.meta),
            ],
          ),
        ),
        if (countRevision != null && countOf != null)
          ValueListenableBuilder<int>(
            valueListenable: countRevision!,
            builder: (context, _, _) => _countLabel(context, countOf!()),
          )
        else
          _countLabel(context, activeCount),
        if (onToggle != null)
          AnimatedRotation(
            turns: expanded ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: colors.textMuted,
            ),
          ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onToggle == null)
            header
          else
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onToggle,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: header,
                ),
              ),
            ),
          if (expanded) ...[
            const SizedBox(height: 14),
            Container(height: 1, color: colors.textMuted.withValues(alpha: 0.08)),
            const SizedBox(height: 14),
            RepaintBoundary(child: childBuilder(context)),
          ],
        ],
      ),
    );
  }
}
