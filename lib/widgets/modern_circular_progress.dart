import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:koma/theme/app_theme.dart';

/// A sleek, modern custom circular progress loader with a subtle background track,
/// rounded stroke caps, and smooth indeterminate easing rotation.
class ModernCircularProgress extends StatefulWidget {
  final double size;
  final double strokeWidth;
  final Color? color;
  final Color? trackColor;

  const ModernCircularProgress({
    super.key,
    this.size = 32.0,
    this.strokeWidth = 3.0,
    this.color,
    this.trackColor,
  });

  @override
  State<ModernCircularProgress> createState() => _ModernCircularProgressState();
}

class _ModernCircularProgressState extends State<ModernCircularProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor = widget.color ?? context.komaColors.primary;
    final effectiveTrackColor = widget.trackColor ??
        (effectiveColor.withValues(alpha: 0.12));

    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return CustomPaint(
              painter: _ModernCircularProgressPainter(
                progress: _controller.value,
                color: effectiveColor,
                trackColor: effectiveTrackColor,
                strokeWidth: widget.strokeWidth,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ModernCircularProgressPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  _ModernCircularProgressPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    if (radius <= 0) return;

    // 1. Background subtle track ring
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawCircle(center, radius, trackPaint);

    // 2. Dynamic rotating arc with smooth expanding & contracting sweep
    final t = progress;
    final head = Curves.easeInOutCubic.transform(math.min(1.0, t * 1.5));
    final tail = Curves.easeInOutCubic.transform(math.max(0.0, (t - 0.33) * 1.5));

    final rotation = t * 2 * math.pi;
    final startAngle = rotation + (tail * 2 * math.pi);
    final sweepAngle = math.max(0.1, (head - tail) * 1.5 * math.pi);

    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ModernCircularProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
