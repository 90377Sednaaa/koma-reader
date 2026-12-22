import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'unfold_models.dart';

/// Sculptural metallic M3 Expressive collector medallion for Koma Unfold
/// milestones.
///
/// Each [UnfoldMilestoneKind] renders with its own sculpted silhouette and
/// bespoke inner motif:
/// - [UnfoldMilestoneKind.minutes]: Chronograph Circle + 36-tick radial dial
/// - [UnfoldMilestoneKind.chapters]: Sculpted Gem (Rounded Octagon) + page arcs
/// - [UnfoldMilestoneKind.series]: 9-Sided Collector Seal + dashed crest
/// - [UnfoldMilestoneKind.streak]: 10-Point Soft Sunburst + radiant crown
///
/// Higher tiers (`tier >= 7`) unlock the Mythic **Prismatic Diamond**
/// holographic multi-stop metallic rim and rainbow specular foil sheen. Passing
/// a normalized [tilt] offset (`dx`/`dy` in `[-1, 1]`) shifts the specular
/// light, rim gradient angle, and foil sheen in real time.
class UnfoldMilestoneDial extends StatelessWidget {
  const UnfoldMilestoneDial({
    super.key,
    required this.valueText,
    required this.accentColor,
    required this.secondaryColor,
    this.kind = UnfoldMilestoneKind.minutes,
    this.tier = 0,
    this.locked = false,
    this.size = 112,
    this.tilt = Offset.zero,
  });

  final String valueText;
  final Color accentColor;
  final Color secondaryColor;
  final UnfoldMilestoneKind kind;
  final int tier;
  final bool locked;
  final double size;

  /// Normalized 2D collector tilt (`dx`/`dy` in `[-1, 1]`) used to shift the
  /// specular highlight, rim light angle, and holographic foil sheen.
  final Offset tilt;

  bool get _isPrismatic => !locked && tier >= 7;

  @override
  Widget build(BuildContext context) {
    final effectiveAccent = locked ? const Color(0xFF8B93A1) : accentColor;
    final effectiveSecondary = locked ? const Color(0xFF474E5B) : secondaryColor;

    final fontSize = valueText.length >= 6
        ? size * 0.17
        : (valueText.length >= 5
            ? size * 0.19
            : (valueText.length >= 4 ? size * 0.215 : size * 0.255));

    final textColor = locked
        ? Colors.white.withValues(alpha: 0.44)
        : (_isPrismatic
            ? const Color(0xFFF8FAFC)
            : effectiveAccent.withValues(alpha: 0.98));

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(size),
            painter: _MilestoneMedallionPainter(
              accentColor: effectiveAccent,
              secondaryColor: effectiveSecondary,
              kind: kind,
              isPrismatic: _isPrismatic,
              locked: locked,
              tilt: Offset(
                tilt.dx.clamp(-1.0, 1.0),
                tilt.dy.clamp(-1.0, 1.0),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: size * 0.21),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                valueText,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  decoration: TextDecoration.none,
                  color: textColor,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                  shadows: locked
                      ? null
                      : <Shadow>[
                          Shadow(
                            color: effectiveAccent.withValues(
                              alpha: _isPrismatic ? 0.65 : 0.50,
                            ),
                            blurRadius: size * 0.11,
                          ),
                        ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MilestoneMedallionPainter extends CustomPainter {
  const _MilestoneMedallionPainter({
    required this.accentColor,
    required this.secondaryColor,
    required this.kind,
    required this.isPrismatic,
    required this.locked,
    required this.tilt,
  });

  final Color accentColor;
  final Color secondaryColor;
  final UnfoldMilestoneKind kind;
  final bool isPrismatic;
  final bool locked;
  final Offset tilt;

  /// Builds the sculpted M3 Expressive silhouette path for [kind] centered at
  /// [center] with nominal radius [radius].
  Path _buildSilhouette(Offset center, double radius) {
    final path = Path();

    switch (kind) {
      case UnfoldMilestoneKind.minutes:
        // Precision Chronograph Circle
        path.addOval(Rect.fromCircle(center: center, radius: radius));
        return path;

      case UnfoldMilestoneKind.chapters:
        // Sculpted Gem (Rounded Octagon)
        const int sides = 8;
        final pts = <Offset>[];
        for (int i = 0; i < sides; i++) {
          final a = (i / sides) * math.pi * 2 - math.pi / 8;
          pts.add(Offset(
            center.dx + math.cos(a) * radius * 1.03,
            center.dy + math.sin(a) * radius * 1.03,
          ));
        }
        const double round = 0.28;
        for (int i = 0; i < sides; i++) {
          final prev = pts[(i - 1 + sides) % sides];
          final curr = pts[i];
          final next = pts[(i + 1) % sides];
          final p1 = Offset(
            curr.dx + (prev.dx - curr.dx) * round,
            curr.dy + (prev.dy - curr.dy) * round,
          );
          final p2 = Offset(
            curr.dx + (next.dx - curr.dx) * round,
            curr.dy + (next.dy - curr.dy) * round,
          );
          if (i == 0) {
            path.moveTo(p1.dx, p1.dy);
          } else {
            path.lineTo(p1.dx, p1.dy);
          }
          path.quadraticBezierTo(curr.dx, curr.dy, p2.dx, p2.dy);
        }
        path.close();
        return path;

      case UnfoldMilestoneKind.series:
        // 9-Sided Scalloped Collector Seal (M3 Cookie9 silhouette)
        const int lobes = 9;
        const int steps = 144;
        for (int i = 0; i <= steps; i++) {
          final t = (i / steps) * math.pi * 2 - math.pi / 2;
          final r = radius * (0.94 + 0.065 * math.cos(lobes * t));
          final x = center.dx + math.cos(t) * r;
          final y = center.dy + math.sin(t) * r;
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        path.close();
        return path;

      case UnfoldMilestoneKind.streak:
        // 10-Point Soft Sunburst Emblem (M3 SoftBurst silhouette)
        const int rays = 10;
        const int steps = 160;
        for (int i = 0; i <= steps; i++) {
          final t = (i / steps) * math.pi * 2 - math.pi / 2;
          final r = radius * (0.91 + 0.092 * math.cos(rays * t));
          final x = center.dx + math.cos(t) * r;
          final y = center.dy + math.sin(t) * r;
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        path.close();
        return path;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final outerRadius = radius * 0.89;
    final rect = Rect.fromCircle(center: center, radius: outerRadius);

    // 1. Atmospheric outer bloom (suppressed when locked).
    if (!locked) {
      final bloomPaint = Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            accentColor.withValues(alpha: isPrismatic ? 0.30 : 0.24),
            secondaryColor.withValues(alpha: isPrismatic ? 0.16 : 0.11),
            Colors.transparent,
          ],
          stops: const <double>[0.42, 0.76, 1.0],
        ).createShader(Offset.zero & size);
      canvas.drawCircle(center, radius, bloomPaint);
    }

    // 2. Recessed anodized interior face clipped to the sculpted silhouette.
    final facePath = _buildSilhouette(center, outerRadius);
    final faceCenterAlign = Alignment(
      (-0.28 + tilt.dx * 0.42).clamp(-0.9, 0.9),
      (-0.32 + tilt.dy * 0.42).clamp(-0.9, 0.9),
    );
    final innerBgPaint = Paint()
      ..shader = RadialGradient(
        center: faceCenterAlign,
        radius: 1.08,
        colors: locked
            ? const <Color>[Color(0xFF1F222A), Color(0xFF0A0B0F)]
            : isPrismatic
                ? const <Color>[
                    Color(0xFF23283D),
                    Color(0xFF111320),
                    Color(0xFF06070B),
                  ]
                : <Color>[
                    Color.lerp(const Color(0xFF1A202D), accentColor, 0.17)!,
                    Color.lerp(const Color(0xFF0A0D13), secondaryColor, 0.08)!,
                    const Color(0xFF050608),
                  ],
        stops: locked ? const [0.0, 1.0] : const [0.0, 0.56, 1.0],
      ).createShader(rect);
    canvas.drawPath(facePath, innerBgPaint);

    // Clip interior motifs + dynamic foil sheen inside the sculpted shape.
    final bezelWidth = (size.shortestSide * 0.072).clamp(4.0, 14.0);
    final innerFieldRadius = outerRadius - bezelWidth * 0.96;

    canvas.save();
    canvas.clipPath(facePath);

    // 3. Category-specific inner sculptural motif.
    switch (kind) {
      case UnfoldMilestoneKind.minutes:
        _paintMinutesChronograph(canvas, center, innerFieldRadius, size);
      case UnfoldMilestoneKind.chapters:
        _paintChaptersArcWaves(canvas, center, innerFieldRadius, size);
      case UnfoldMilestoneKind.series:
        _paintSeriesSealRing(canvas, center, innerFieldRadius, size);
      case UnfoldMilestoneKind.streak:
        _paintStreakRadiantCrown(canvas, center, innerFieldRadius, size);
    }

    // 4. Interactive collector foil sheen / specular glint tracking [tilt].
    if (!locked) {
      final glintCenter = Offset(
        center.dx - outerRadius * 0.36 + tilt.dx * outerRadius * 0.85,
        center.dy - outerRadius * 0.36 + tilt.dy * outerRadius * 0.85,
      );
      final glintRadius = outerRadius * (isPrismatic ? 0.96 : 0.72);
      final glintPaint = Paint()
        ..shader = RadialGradient(
          colors: isPrismatic
              ? <Color>[
                  Colors.white.withValues(alpha: 0.42),
                  const Color(0xFF38BDF8).withValues(alpha: 0.22),
                  const Color(0xFFC084FC).withValues(alpha: 0.18),
                  const Color(0xFFFBBF24).withValues(alpha: 0.11),
                  Colors.transparent,
                ]
              : <Color>[
                  Colors.white.withValues(alpha: 0.34),
                  accentColor.withValues(alpha: 0.12),
                  Colors.transparent,
                ],
          stops: isPrismatic
              ? const [0.0, 0.28, 0.55, 0.80, 1.0]
              : const [0.0, 0.45, 1.0],
        ).createShader(
          Rect.fromCircle(center: glintCenter, radius: glintRadius),
        );
      canvas.drawRect(Offset.zero & size, glintPaint);
    }

    canvas.restore();

    // 5. 3D-lit beveled metallic rim following the exact sculpted silhouette.
    final bezelPath = _buildSilhouette(center, outerRadius - bezelWidth * 0.28);
    final sweepRotation = -math.pi * 0.80 + tilt.dx * 0.9 + tilt.dy * 0.55;
    final bezelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = bezelWidth
      ..strokeJoin = StrokeJoin.round
      ..shader = SweepGradient(
        transform: GradientRotation(sweepRotation),
        colors: locked
            ? const <Color>[
                Color(0xFF303540),
                Color(0xFF6B7280),
                Color(0xFF9CA3AF),
                Color(0xFF374151),
                Color(0xFF6B7280),
                Color(0xFF303540),
              ]
            : isPrismatic
                ? <Color>[
                    const Color(0xFF38BDF8),
                    Colors.white,
                    const Color(0xFFC084FC),
                    const Color(0xFFF472B6),
                    const Color(0xFFFDE047),
                    const Color(0xFF34D399),
                    const Color(0xFF38BDF8),
                  ]
                : <Color>[
                    secondaryColor,
                    accentColor,
                    Colors.white.withValues(alpha: 0.92),
                    Color.lerp(accentColor, secondaryColor, 0.45)!,
                    secondaryColor,
                    Colors.white.withValues(alpha: 0.72),
                    secondaryColor,
                  ],
        stops: locked
            ? const [0.0, 0.22, 0.40, 0.62, 0.82, 1.0]
            : const [0.0, 0.18, 0.34, 0.52, 0.70, 0.86, 1.0],
      ).createShader(rect);
    canvas.drawPath(bezelPath, bezelPaint);

    // Outer razor specular hairline along the silhouette perimeter.
    final outerHighlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.shortestSide * 0.011).clamp(0.9, 2.0)
      ..color = Colors.white.withValues(alpha: locked ? 0.12 : 0.28);
    canvas.drawPath(_buildSilhouette(center, outerRadius - 0.6), outerHighlight);

    // Inner recessed bevel shadow separating rim from motif field.
    final innerRimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: locked ? 0.09 : 0.20);
    canvas.drawPath(
      _buildSilhouette(center, innerFieldRadius),
      innerRimPaint,
    );
  }

  /// Minutes Read: Sculptural chronograph tick dial with rhythmic wave lengths
  /// above and below the numeral.
  void _paintMinutesChronograph(
    Canvas canvas,
    Offset center,
    double fieldRadius,
    Size size,
  ) {
    const int tickCount = 36;
    final outerR = fieldRadius * 0.92;
    final strokeW = (size.shortestSide * 0.017).clamp(1.2, 3.0);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeW;

    for (int i = 0; i < tickCount; i++) {
      final angle = (i / tickCount) * math.pi * 2 - math.pi / 2;
      final sinA = math.sin(angle);
      final cosA = math.cos(angle);

      if (sinA.abs() < 0.25) continue;

      final isMajor = i % 3 == 0;
      final waveFactor = 0.72 + 0.28 * sinA.abs();
      final tickLen = fieldRadius * (isMajor ? 0.23 : 0.14) * waveFactor;
      final innerR = outerR - tickLen;

      paint.color = accentColor.withValues(
        alpha: locked ? (isMajor ? 0.32 : 0.16) : (isMajor ? 0.88 : 0.48),
      );

      canvas.drawLine(
        Offset(center.dx + cosA * innerR, center.dy + sinA * innerR),
        Offset(center.dx + cosA * outerR, center.dy + sinA * outerR),
        paint,
      );
    }
  }

  /// Chapters Read: Concentric layered arc ribbons sweeping above & below
  /// like stacked manga pages/volumes in motion.
  void _paintChaptersArcWaves(
    Canvas canvas,
    Offset center,
    double fieldRadius,
    Size size,
  ) {
    final strokeW = (size.shortestSide * 0.020).clamp(1.4, 3.4);
    final radii = <double>[
      fieldRadius * 0.90,
      fieldRadius * 0.75,
      fieldRadius * 0.60,
    ];
    final sweeps = <double>[math.pi * 0.58, math.pi * 0.44, math.pi * 0.30];

    for (int i = 0; i < radii.length; i++) {
      final r = radii[i];
      final sweep = sweeps[i];
      final alpha = locked ? (0.28 - i * 0.05) : (0.86 - i * 0.18);
      final arcColor = i == 1
          ? Color.lerp(accentColor, secondaryColor, 0.38)!
          : accentColor;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round
        ..color = arcColor.withValues(alpha: alpha);

      final rect = Rect.fromCircle(center: center, radius: r);
      canvas.drawArc(rect, -math.pi / 2 - sweep / 2, sweep, false, paint);
      canvas.drawArc(rect, math.pi / 2 - sweep / 2, sweep, false, paint);
    }
  }

  /// Series Explored: Concentric collector seal dashed crest framing the count.
  void _paintSeriesSealRing(
    Canvas canvas,
    Offset center,
    double fieldRadius,
    Size size,
  ) {
    const int dashes = 24;
    final r = fieldRadius * 0.82;
    final strokeW = (size.shortestSide * 0.015).clamp(1.1, 2.6);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..color = accentColor.withValues(alpha: locked ? 0.24 : 0.62);

    final rect = Rect.fromCircle(center: center, radius: r);
    const double step = (math.pi * 2) / dashes;
    for (int i = 0; i < dashes; i++) {
      final start = i * step - math.pi / 2;
      canvas.drawArc(rect, start, step * 0.48, false, paint);
    }
  }

  /// Streak: Radiant crown ticks above and below the streak badge.
  void _paintStreakRadiantCrown(
    Canvas canvas,
    Offset center,
    double fieldRadius,
    Size size,
  ) {
    const int rays = 16;
    final innerR = fieldRadius * 0.68;
    final outerR = fieldRadius * 0.92;
    final strokeW = (size.shortestSide * 0.018).clamp(1.3, 3.0);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeW;

    for (int i = 0; i < rays; i++) {
      final angle = (i / rays) * math.pi * 2 - math.pi / 2;
      final sinA = math.sin(angle);
      final cosA = math.cos(angle);
      if (sinA.abs() < 0.34) continue;

      final isMajor = i % 2 == 0;
      paint.color = (isMajor ? accentColor : secondaryColor).withValues(
        alpha: locked ? 0.24 : (isMajor ? 0.84 : 0.56),
      );
      canvas.drawLine(
        Offset(center.dx + cosA * innerR, center.dy + sinA * innerR),
        Offset(center.dx + cosA * outerR, center.dy + sinA * outerR),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_MilestoneMedallionPainter oldDelegate) {
    return oldDelegate.accentColor != accentColor ||
        oldDelegate.secondaryColor != secondaryColor ||
        oldDelegate.kind != kind ||
        oldDelegate.isPrismatic != isPrismatic ||
        oldDelegate.locked != locked ||
        oldDelegate.tilt != tilt;
  }
}
