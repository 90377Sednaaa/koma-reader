import 'package:material_ui/material_ui.dart';

/// Mihon-style "Mark previous as read" icon featuring a checkmark with a
/// downward arrow in the lower-right quadrant.
class MarkPreviousReadIcon extends StatelessWidget {
  const MarkPreviousReadIcon({
    super.key,
    this.size = 24,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size(size, size),
        painter: MarkPreviousReadPainter(color: effectiveColor),
      ),
    );
  }
}

class MarkPreviousReadPainter extends CustomPainter {
  const MarkPreviousReadPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24.0;
    final strokeWidth = 2.2 * scale;

    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    // 1. Checkmark
    final checkPath = Path()
      ..moveTo(2.5 * scale, 12.0 * scale)
      ..lineTo(7.5 * scale, 17.0 * scale)
      ..lineTo(20.5 * scale, 4.0 * scale);
    canvas.drawPath(checkPath, paint);

    // 2. Downward Arrow
    // Vertical stem
    final arrowStem = Path()
      ..moveTo(17.5 * scale, 11.5 * scale)
      ..lineTo(17.5 * scale, 21.0 * scale);
    canvas.drawPath(arrowStem, paint);

    // Arrowhead
    final arrowhead = Path()
      ..moveTo(13.5 * scale, 17.0 * scale)
      ..lineTo(17.5 * scale, 21.0 * scale)
      ..lineTo(21.5 * scale, 17.0 * scale);
    canvas.drawPath(arrowhead, paint);
  }

  @override
  bool shouldRepaint(covariant MarkPreviousReadPainter oldDelegate) =>
      oldDelegate.color != color;
}
