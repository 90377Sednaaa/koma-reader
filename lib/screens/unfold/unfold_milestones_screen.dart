import 'package:material_ui/material_ui.dart';
import 'package:koma/screens/unfold/unfold_archive_screen.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_share_card.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/koma_motion.dart';
import 'package:koma/widgets/koma_expressive_progress.dart';
import 'package:koma/widgets/pressable.dart';

const List<String> _kMilestoneMonths = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _formatMilestoneDate(DateTime date) {
  final local = date.toLocal();
  return '${_kMilestoneMonths[local.month - 1]} ${local.day}';
}

/// Dedicated full-screen Milestones gallery inspired by Apple Music Replay:
/// a 3-column grid displaying earned tier-colored medallions and upcoming
/// locked milestones, each clickable to open [UnfoldMilestoneDetailScreen].
class UnfoldMilestonesScreen extends StatelessWidget {
  const UnfoldMilestonesScreen({
    super.key,
    required this.year,
    required this.milestones,
  });

  final int year;
  final List<UnfoldMilestone> milestones;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: colors.background,
      body: Stack(
        children: [
          CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(height: topInset + 60),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Milestones',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: colors.textPrimary,
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$year',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: colors.textMuted,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 36),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.crossAxisExtent < 320 ? 2 : 3;
                    return SliverGrid.builder(
                      itemCount: milestones.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 22,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.72,
                      ),
                      itemBuilder: (context, index) {
                        final milestone = milestones[index];
                        return _MilestoneGridTile(
                          milestone: milestone,
                          colors: colors,
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => UnfoldMilestoneDetailScreen(
                                  year: year,
                                  milestone: milestone,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
          Positioned(
            top: topInset + 8,
            left: 16,
            child: UnfoldFloatingCircleAction(
              tooltip: 'Back',
              icon: Icons.arrow_back_rounded,
              colors: colors,
              isDark: isDark,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }
}

class _MilestoneGridTile extends StatelessWidget {
  const _MilestoneGridTile({
    required this.milestone,
    required this.colors,
    required this.onTap,
  });

  final UnfoldMilestone milestone;
  final KomaColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = milestone.unlocked
        ? _formatMilestoneDate(milestone.reachedAt)
        : '${milestone.currentProgress}/${milestone.threshold}';

    return PressableScale(
      onTap: onTap,
      semanticLabel: '${milestone.displayValue} ${milestone.label}. $subtitle.',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          UnfoldMilestoneDial(
            valueText: milestone.displayValue,
            accentColor: Color(milestone.accentHex),
            secondaryColor: Color(milestone.secondaryHex),
            kind: milestone.kind,
            tier: milestone.tier,
            locked: !milestone.unlocked,
            size: 98,
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Poppins',
              color: colors.textMuted,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 1),
          Text(
            milestone.shortLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Poppins',
              color: milestone.unlocked
                  ? colors.textPrimary
                  : colors.textMuted.withValues(alpha: 0.72),
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen single Milestone Detail showcase (inspired by Apple Music Replay):
/// displays the oversized sculpted medallion, attainment date (or progress),
/// and a share button that exports a crisp milestone card.
class UnfoldMilestoneDetailScreen extends StatefulWidget {
  const UnfoldMilestoneDetailScreen({
    super.key,
    required this.year,
    required this.milestone,
  });

  final int year;
  final UnfoldMilestone milestone;

  @override
  State<UnfoldMilestoneDetailScreen> createState() =>
      _UnfoldMilestoneDetailScreenState();
}

class _UnfoldMilestoneDetailScreenState
    extends State<UnfoldMilestoneDetailScreen>
    with TickerProviderStateMixin {
  final GlobalKey _shareKey = GlobalKey();

  /// Normalized collector tilt (`-1.0..1.0`) driven by pan drag and returned
  /// to flat with an M3 Expressive spring on release.
  late final AnimationController _tiltX = AnimationController(
    vsync: this,
    lowerBound: -1.35,
    upperBound: 1.35,
    value: 0.0,
  );
  late final AnimationController _tiltY = AnimationController(
    vsync: this,
    lowerBound: -1.35,
    upperBound: 1.35,
    value: 0.0,
  );

  @override
  void dispose() {
    _tiltX.dispose();
    _tiltY.dispose();
    super.dispose();
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (KomaMotion.reducedOf(context)) return;
    _tiltX.value = (_tiltX.value + details.delta.dx / 110.0).clamp(-1.0, 1.0);
    _tiltY.value = (_tiltY.value + details.delta.dy / 110.0).clamp(-1.0, 1.0);
  }

  void _onPanEnd([DragEndDetails? _]) {
    if (KomaMotion.reducedOf(context)) {
      _tiltX.value = 0.0;
      _tiltY.value = 0.0;
      return;
    }
    _tiltX.springTo(0.0, spring: KomaSprings.expressiveFastSpatial);
    _tiltY.springTo(0.0, spring: KomaSprings.expressiveFastSpatial);
  }

  Future<void> _shareMilestone() async {
    _tiltX.value = 0.0;
    _tiltY.value = 0.0;
    await shareUnfoldCard(
      context,
      _shareKey,
      label: '${widget.milestone.displayValue} ${widget.milestone.label}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final milestone = widget.milestone;
    final accent = Color(milestone.accentHex);
    final secondary = Color(milestone.secondaryHex);

    final reachedLine = milestone.unlocked
        ? 'Reached ${_formatMilestoneDate(milestone.reachedAt)}'
        : '${milestone.currentProgress} of ${milestone.threshold} in ${widget.year}';

    final progressRatio = milestone.threshold > 0
        ? (milestone.currentProgress / milestone.threshold).clamp(0.0, 1.0)
        : 0.0;

    return Scaffold(
      backgroundColor: isDark ? Colors.black : colors.background,
      body: Stack(
        children: [
          // Full-bleed shareable canvas (opaque backdrop + halo + medallion +
          // typography). The opaque ColoredBox sits inside the RepaintBoundary
          // because BoxDecoration ignores `color` whenever `gradient` is set,
          // which previously exported a transparent PNG (white in share sheets).
          Positioned.fill(
            child: RepaintBoundary(
              key: _shareKey,
              child: ColoredBox(
                color: isDark ? Colors.black : colors.background,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: milestone.unlocked
                        ? RadialGradient(
                            center: const Alignment(0.0, -0.06),
                            radius: 0.78,
                            colors: [
                              accent.withValues(alpha: isDark ? 0.16 : 0.10),
                              secondary.withValues(alpha: isDark ? 0.06 : 0.03),
                              Colors.transparent,
                            ],
                            stops: const [0.0, 0.45, 1.0],
                          )
                        : null,
                  ),
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        topInset + 72,
                        24,
                        bottomInset + 40,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onPanUpdate: _onPanUpdate,
                            onPanEnd: _onPanEnd,
                            onPanCancel: _onPanEnd,
                            child: AnimatedBuilder(
                              animation: Listenable.merge([_tiltX, _tiltY]),
                              builder: (context, _) {
                                final tx = _tiltX.value;
                                final ty = _tiltY.value;
                                final matrix = Matrix4.identity()
                                  ..setEntry(3, 2, 0.0014)
                                  ..rotateY(tx * 0.28)
                                  ..rotateX(-ty * 0.28);
                                return Transform(
                                  alignment: Alignment.center,
                                  transform: matrix,
                                  child: UnfoldMilestoneDial(
                                    valueText: milestone.displayValue,
                                    accentColor: accent,
                                    secondaryColor: secondary,
                                    kind: milestone.kind,
                                    tier: milestone.tier,
                                    locked: !milestone.unlocked,
                                    size: 224,
                                    tilt: Offset(tx, ty),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 34),
                          Text(
                            milestone.fullHeadline,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              color: colors.textPrimary,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            reachedLine,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              color: colors.textMuted,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (!milestone.unlocked) ...[
                            const SizedBox(height: 18),
                            SizedBox(
                              width: 200,
                              child: KomaLinearProgressIndicator(
                                value: progressRatio,
                                wavy: false,
                                minHeight: 6,
                                trackColor: colors.surfaceHigh,
                                color: accent,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Floating Back + Share buttons
          Positioned(
            top: topInset + 8,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                UnfoldFloatingCircleAction(
                  tooltip: 'Back',
                  icon: Icons.arrow_back_rounded,
                  colors: colors,
                  isDark: isDark,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                if (milestone.unlocked)
                  UnfoldFloatingCircleAction(
                    tooltip: 'Share milestone',
                    icon: Icons.share_rounded,
                    colors: colors,
                    isDark: isDark,
                    onTap: _shareMilestone,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
