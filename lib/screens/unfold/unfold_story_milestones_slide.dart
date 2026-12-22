import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/koma_motion.dart';
import 'unfold_milestone_dial.dart';
import 'unfold_models.dart';
import 'unfold_slide_entrance.dart';
import 'unfold_text_animations.dart';
import 'unfold_visuals.dart';

const List<String> _kStoryMonthsShort = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Creative Yearly Story slide showcasing the reader's unlocked milestones for
/// the year:
/// - **Hero Medallion**: enters with a 3D perspective coin-flip + M3 Expressive
///   spring landing, an expanding light shockwave ring + radial sparkle burst,
///   then settles into a live ambient figure-8 3D foil tilt that sweeps light
///   across the metallic bezel and Prismatic Diamond sheen.
/// - **Supporting Trophy Arc**: up to 4 additional category-diverse badges pop
///   in with staggered M3 spring bounces and gentle phase-offset floating.
class UnfoldStoryMilestonesSlide extends StatefulWidget {
  const UnfoldStoryMilestonesSlide({
    super.key,
    required this.year,
    required this.milestones,
    required this.palette,
    required this.isPaused,
  });

  final int year;
  final List<UnfoldMilestone> milestones;
  final UnfoldPalette palette;
  final bool isPaused;

  @override
  State<UnfoldStoryMilestonesSlide> createState() =>
      _UnfoldStoryMilestonesSlideState();
}

class _UnfoldStoryMilestonesSlideState extends State<UnfoldStoryMilestonesSlide>
    with TickerProviderStateMixin {
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  );

  late final AnimationController _ambient = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5400),
  );

  late UnfoldMilestone _hero;
  late List<UnfoldMilestone> _supporting;
  int _extraCount = 0;

  @override
  void initState() {
    super.initState();
    _selectShowcaseBadges();
    _entrance.forward();
    if (!widget.isPaused) {
      _ambient.repeat();
    }
  }

  @override
  void didUpdateWidget(UnfoldStoryMilestonesSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.milestones, widget.milestones)) {
      _selectShowcaseBadges();
    }
    if (widget.isPaused != oldWidget.isPaused) {
      if (widget.isPaused) {
        _ambient.stop();
      } else {
        _ambient.repeat();
      }
    }
  }

  void _selectShowcaseBadges() {
    final sorted = List<UnfoldMilestone>.from(widget.milestones)
      ..sort((a, b) {
        final tierCmp = b.tier.compareTo(a.tier);
        if (tierCmp != 0) return tierCmp;
        return b.threshold.compareTo(a.threshold);
      });

    _hero = sorted.first;
    final rest = sorted.skip(1).toList();

    // Prefer diverse categories for the supporting trophy row so the user sees
    // all their distinct M3 silhouettes (Gem, Circle, Seal, Sunburst).
    final picked = <UnfoldMilestone>[];
    final seenKinds = <UnfoldMilestoneKind>{_hero.kind};
    for (final m in rest) {
      if (picked.length >= 4) break;
      if (seenKinds.add(m.kind)) {
        picked.add(m);
      }
    }
    for (final m in rest) {
      if (picked.length >= 4) break;
      if (!picked.contains(m)) {
        picked.add(m);
      }
    }

    _supporting = picked;
    _extraCount = math.max(0, sorted.length - 1 - picked.length);
  }

  @override
  void dispose() {
    _entrance.dispose();
    _ambient.dispose();
    super.dispose();
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    return '${_kStoryMonthsShort[local.month - 1]} ${local.day}';
  }

  @override
  Widget build(BuildContext context) {
    final reduced = KomaMotion.reducedOf(context);
    final heroAccent = Color(_hero.accentHex);
    final heroSecondary = Color(_hero.secondaryHex);
    final total = widget.milestones.length;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // 1. Kicker Pill
        UnfoldSlideEntrance(
          tier: 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.26)),
            ),
            child: Text(
              'MILESTONES UNLOCKED • ${widget.year}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.5,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 2. Rolling Award Count Headline
        UnfoldSlideEntrance(
          tier: 2,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                KomaRollingCounter(
                  target: total,
                  duration: const Duration(milliseconds: 520),
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    color: widget.palette.accent,
                    fontSize: 34,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.0,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  total == 1 ? 'Award Earned' : 'Awards Earned',
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),

        // 3. Centerpiece Hero Medallion with 3D Coin-Flip Landing, Shockwave
        //    Pulse, Sparkle Burst & Living Figure-8 Foil Tilt
        AnimatedBuilder(
          animation: Listenable.merge([_entrance, _ambient]),
          builder: (context, _) {
            final enterT = reduced ? 1.0 : _entrance.value;
            final heroPhase = const Interval(
              0.08,
              0.74,
              curve: KomaSpringCurves.expressiveDefaultSpatial,
            ).transform(enterT);
            final heroOpacity = const Interval(
              0.04,
              0.32,
              curve: KomaEasing.emphasizedDecelerate,
            ).transform(enterT).clamp(0.0, 1.0);

            // Shockwave & sparkle burst right as the medallion settles.
            final burstT = const Interval(
              0.24,
              0.92,
              curve: Curves.easeOutCubic,
            ).transform(enterT);

            // Ambient figure-8 3D foil sweep once landed.
            final ambAngle = reduced ? 0.0 : _ambient.value * math.pi * 2.0;
            final ambBlend = const Interval(0.65, 1.0).transform(enterT);
            final tiltX = math.sin(ambAngle) * 0.44 * ambBlend;
            final tiltY = math.cos(ambAngle * 2.0) * 0.24 * ambBlend;

            // Coin-flip rotation transitions seamlessly into the ambient 3D tilt.
            final flipY = (1.0 - heroPhase) * (math.pi * 0.78);
            final scale = (0.48 + 0.52 * heroPhase).clamp(0.35, 1.15);

            final matrix = Matrix4.identity()
              ..setEntry(3, 2, 0.0014)
              ..rotateY(flipY + tiltX * 0.26)
              ..rotateX(-tiltY * 0.24);

            return SizedBox(
              width: 224,
              height: 196,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Radial shockwave halo + subtle sparkle burst
                  if (!reduced && burstT > 0.01 && burstT < 0.99)
                    CustomPaint(
                      size: const Size(224, 196),
                      painter: _MilestoneBurstPainter(
                        progress: burstT,
                        accent: heroAccent,
                        secondary: heroSecondary,
                      ),
                    ),
                  // Breathing ambient glow disc behind the hero badge
                  Container(
                    width: 174,
                    height: 174,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          heroAccent.withValues(alpha: 0.24 * heroOpacity),
                          heroSecondary.withValues(alpha: 0.08 * heroOpacity),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                  Opacity(
                    opacity: heroOpacity,
                    child: Transform.scale(
                      scale: scale,
                      child: Transform(
                        alignment: Alignment.center,
                        transform: matrix,
                        child: UnfoldMilestoneDial(
                          valueText: _hero.displayValue,
                          accentColor: heroAccent,
                          secondaryColor: heroSecondary,
                          kind: _hero.kind,
                          tier: _hero.tier,
                          size: 162,
                          tilt: Offset(tiltX, tiltY),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),

        // 4. Hero Prestige Glass Card
        UnfoldSlideEntrance(
          tier: 3,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0x990A0D16),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: heroAccent.withValues(alpha: 0.34),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _hero.fullHeadline,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Reached ${_formatDate(_hero.reachedAt)}',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white.withValues(alpha: 0.76),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),

        // 5. Staggered Supporting Badges Row with Phase-Offset Floating
        if (_supporting.isNotEmpty) ...[
          const SizedBox(height: 22),
          AnimatedBuilder(
            animation: Listenable.merge([_entrance, _ambient]),
            builder: (context, _) {
              final enterT = reduced ? 1.0 : _entrance.value;
              final ambAngle = reduced ? 0.0 : _ambient.value * math.pi * 2.0;

              return Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (int i = 0; i < _supporting.length; i++)
                    _buildSupportingBadge(
                      milestone: _supporting[i],
                      index: i,
                      enterT: enterT,
                      ambAngle: ambAngle,
                      reduced: reduced,
                    ),
                  if (_extraCount > 0)
                    Opacity(
                      opacity: const Interval(
                        0.72,
                        1.0,
                        curve: KomaEasing.emphasizedDecelerate,
                      ).transform(enterT).clamp(0.0, 1.0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                        ),
                        child: Text(
                          '+$_extraCount more',
                          style: const TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildSupportingBadge({
    required UnfoldMilestone milestone,
    required int index,
    required double enterT,
    required double ambAngle,
    required bool reduced,
  }) {
    final start = (0.34 + index * 0.11).clamp(0.0, 0.72);
    final end = (start + 0.34).clamp(0.35, 1.0);
    final pop = reduced
        ? 1.0
        : Interval(
            start,
            end,
            curve: KomaSpringCurves.expressiveFastSpatial,
          ).transform(enterT);
    final opacity = reduced
        ? 1.0
        : Interval(
            start,
            (start + 0.18).clamp(0.1, 1.0),
            curve: KomaEasing.emphasizedDecelerate,
          ).transform(enterT).clamp(0.0, 1.0);

    // Subtle phase-staggered weightless bobbing + gentle tilt sheen.
    final bobY = reduced ? 0.0 : math.sin(ambAngle + index * 1.35) * 3.0;
    final miniTiltX =
        reduced ? 0.0 : math.cos(ambAngle + index * 1.1) * 0.32;
    final scale = (0.40 + 0.60 * pop).clamp(0.35, 1.12);

    return Opacity(
      opacity: opacity,
      child: Transform.translate(
        offset: Offset(0, (1.0 - pop) * 18.0 + bobY),
        child: Transform.scale(
          scale: scale,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UnfoldMilestoneDial(
                valueText: milestone.displayValue,
                accentColor: Color(milestone.accentHex),
                secondaryColor: Color(milestone.secondaryHex),
                kind: milestone.kind,
                tier: milestone.tier,
                size: 66,
                tilt: Offset(miniTiltX, 0),
              ),
              const SizedBox(height: 4),
              Text(
                milestone.shortLabel,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Paints an expanding halo shockwave ring and 8 radial starlight sparkles as
/// the hero milestone medallion lands in the Yearly Story slide.
class _MilestoneBurstPainter extends CustomPainter {
  const _MilestoneBurstPainter({
    required this.progress,
    required this.accent,
    required this.secondary,
  });

  final double progress;
  final Color accent;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final fade = (1.0 - progress).clamp(0.0, 1.0);

    // Expanding luminous shockwave ring.
    final ringRadius = 56.0 + progress * 58.0;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (3.2 * fade).clamp(0.6, 3.2)
      ..color = accent.withValues(alpha: 0.55 * fade);
    canvas.drawCircle(center, ringRadius, ringPaint);

    // 8 radial light particles bursting softly outward.
    const int count = 8;
    for (int i = 0; i < count; i++) {
      final angle = (i / count) * math.pi * 2.0 + math.pi / 8.0;
      final dist = 62.0 + progress * (i.isEven ? 48.0 : 36.0);
      final pt = Offset(
        center.dx + math.cos(angle) * dist,
        center.dy + math.sin(angle) * dist,
      );
      final r = (i.isEven ? 3.2 : 2.2) * fade;
      final dotPaint = Paint()
        ..color = (i.isEven ? Colors.white : secondary)
            .withValues(alpha: 0.78 * fade);
      canvas.drawCircle(pt, r, dotPaint);
    }
  }

  @override
  bool shouldRepaint(_MilestoneBurstPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.accent != accent ||
      oldDelegate.secondary != secondary;
}
