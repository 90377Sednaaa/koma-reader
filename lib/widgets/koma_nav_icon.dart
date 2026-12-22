import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Custom vector destinations shared across phone `PillNavBar` and tablet
/// `NavigationRail`.
enum KomaNavIconKind { home, library, updates, profile }

/// Optimized custom vector navigation icon with a one-shot selection animation.
///
/// Drawn directly onto a 24×24 logical canvas via [CustomPainter] (zero SVG
/// XML parsing or asset I/O, zero continuous tickers at rest). Strictly honors
/// [MediaQuery.disableAnimationsOf].
class KomaNavIcon extends StatefulWidget {
  const KomaNavIcon({
    super.key,
    required this.kind,
    required this.selected,
    required this.color,
    this.size = 22.0,
  });

  final KomaNavIconKind kind;
  final bool selected;
  final Color color;
  final double size;

  @override
  State<KomaNavIcon> createState() => _KomaNavIconState();
}

class _KomaNavIconState extends State<KomaNavIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    value: widget.selected ? 1.0 : 0.0,
  );

  @override
  void didUpdateWidget(KomaNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      if (widget.selected) {
        if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
          _controller.value = 1.0;
        } else {
          _controller.forward(from: 0.0);
        }
      } else {
        _controller.stop();
        _controller.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            size: Size.square(widget.size),
            painter: _KomaNavIconPainter(
              kind: widget.kind,
              selected: widget.selected,
              color: widget.color,
              progress: _controller.value,
            ),
          );
        },
      ),
    );
  }
}

class _KomaNavIconPainter extends CustomPainter {
  const _KomaNavIconPainter({
    required this.kind,
    required this.selected,
    required this.color,
    required this.progress,
  });

  final KomaNavIconKind kind;
  final bool selected;
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / 24.0;
    canvas.save();
    canvas.scale(scale, scale);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final t = selected ? progress : 0.0;
    final pop = math.sin(t * math.pi);

    switch (kind) {
      case KomaNavIconKind.home:
        _paintHome(canvas, stroke, fill, pop);
      case KomaNavIconKind.library:
        _paintLibrary(canvas, stroke, fill, pop);
      case KomaNavIconKind.updates:
        _paintUpdates(canvas, stroke, fill, t);
      case KomaNavIconKind.profile:
        _paintProfile(canvas, stroke, fill, pop);
    }

    canvas.restore();
  }

  void _paintHome(Canvas canvas, Paint stroke, Paint fill, double pop) {
    canvas.save();
    canvas.translate(0, -pop * 1.4);

    final house = Path()
      ..moveTo(4.0, 11.2)
      ..lineTo(10.85, 5.1)
      ..quadraticBezierTo(12.0, 4.1, 13.15, 5.1)
      ..lineTo(20.0, 11.2)
      ..lineTo(20.0, 18.2)
      ..quadraticBezierTo(20.0, 20.0, 18.2, 20.0)
      ..lineTo(5.8, 20.0)
      ..quadraticBezierTo(4.0, 20.0, 4.0, 18.2)
      ..close();

    if (selected) {
      final door = Path()
        ..moveTo(9.8, 20.0)
        ..lineTo(9.8, 15.2)
        ..arcToPoint(
          const Offset(14.2, 15.2),
          radius: const Radius.circular(2.2),
          clockwise: true,
        )
        ..lineTo(14.2, 20.0)
        ..close();

      final silhouette = Path.combine(PathOperation.difference, house, door);
      canvas.drawPath(silhouette, fill);
    } else {
      canvas.drawPath(house, stroke);
      final door = Path()
        ..moveTo(9.8, 20.0)
        ..lineTo(9.8, 15.4)
        ..arcToPoint(
          const Offset(14.2, 15.4),
          radius: const Radius.circular(2.2),
          clockwise: true,
        )
        ..lineTo(14.2, 20.0);
      canvas.drawPath(door, stroke);
    }

    canvas.restore();
  }

  void _paintLibrary(Canvas canvas, Paint stroke, Paint fill, double pop) {
    final backEdge = Path()
      ..moveTo(8.5, 4.2)
      ..lineTo(18.0, 4.2)
      ..quadraticBezierTo(19.6, 4.2, 19.6, 5.8)
      ..lineTo(19.6, 16.4);
    canvas.drawPath(backEdge, stroke);

    final frontRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(4.4, 7.0, 12.4, 13.0),
      const Radius.circular(2.4),
    );

    final ribbonDip = pop * 2.0;
    final ribbonBottom = 13.6 + ribbonDip;

    if (selected) {
      final bookPath = Path()..addRRect(frontRect);
      final ribbonCut = Path()
        ..moveTo(9.0, 6.8)
        ..lineTo(13.2, 6.8)
        ..lineTo(13.2, ribbonBottom)
        ..lineTo(11.1, ribbonBottom - 1.7)
        ..lineTo(9.0, ribbonBottom)
        ..close();

      final silhouette =
          Path.combine(PathOperation.difference, bookPath, ribbonCut);
      canvas.drawPath(silhouette, fill);
    } else {
      canvas.drawRRect(frontRect, stroke);
      final ribbon = Path()
        ..moveTo(9.1, 7.2)
        ..lineTo(9.1, 13.2)
        ..lineTo(11.1, 11.7)
        ..lineTo(13.1, 13.2)
        ..lineTo(13.1, 7.2);
      canvas.drawPath(ribbon, stroke);
    }
  }

  void _paintUpdates(Canvas canvas, Paint stroke, Paint fill, double t) {
    final decay = (1.0 - t);
    final domeAngle = selected
        ? math.sin(t * math.pi * 2.5) * decay * 0.24
        : 0.0;
    final clapperT = (t - 0.08).clamp(0.0, 1.0);
    final clapperOffset = selected
        ? math.sin(clapperT * math.pi * 2.5) * decay * 2.4
        : 0.0;

    // Damped pendulum swing around the top crown pivot.
    canvas.save();
    canvas.translate(12.0, 4.2);
    canvas.rotate(domeAngle);
    canvas.translate(-12.0, -4.2);

    final dome = Path()
      ..moveTo(12.0, 4.2)
      ..lineTo(12.0, 5.2)
      ..moveTo(6.6, 12.0)
      ..cubicTo(6.6, 8.2, 8.9, 5.6, 12.0, 5.6)
      ..cubicTo(15.1, 5.6, 17.4, 8.2, 17.4, 12.0)
      ..lineTo(18.0, 15.1)
      ..quadraticBezierTo(18.2, 16.4, 16.9, 16.4)
      ..lineTo(7.1, 16.4)
      ..quadraticBezierTo(5.8, 16.4, 6.0, 15.1)
      ..close();

    if (selected) {
      // Top crown knob + filled dome silhouette.
      final knob = Path()..addOval(Rect.fromCircle(center: const Offset(12.0, 4.6), radius: 1.25));
      final body = Path()
        ..moveTo(6.6, 12.0)
        ..cubicTo(6.6, 8.2, 8.9, 5.6, 12.0, 5.6)
        ..cubicTo(15.1, 5.6, 17.4, 8.2, 17.4, 12.0)
        ..lineTo(18.0, 15.1)
        ..quadraticBezierTo(18.2, 16.4, 16.9, 16.4)
        ..lineTo(7.1, 16.4)
        ..quadraticBezierTo(5.8, 16.4, 6.0, 15.1)
        ..close();
      canvas.drawPath(knob, fill);
      canvas.drawPath(body, fill);
    } else {
      canvas.drawPath(dome, stroke);
    }

    canvas.restore();

    // Slightly counter-phased hanging clapper underneath.
    final clapperCenter = Offset(12.0 + clapperOffset, 18.8);
    if (selected) {
      canvas.drawCircle(clapperCenter, 1.85, fill);
    } else {
      final clapperArc = Path()
        ..moveTo(9.9, 18.2)
        ..quadraticBezierTo(12.0, 20.6, 14.1, 18.2);
      canvas.drawPath(clapperArc, stroke);
    }
  }

  void _paintProfile(Canvas canvas, Paint stroke, Paint fill, double pop) {
    final headCenter = Offset(12.0, 8.4 - pop * 1.5);
    final shoulderShift = pop * 0.55;

    final shoulders = Path()
      ..moveTo(5.2, 19.6)
      ..cubicTo(5.2, 15.6 - shoulderShift, 8.2, 13.7 - shoulderShift, 12.0,
          13.7 - shoulderShift)
      ..cubicTo(15.8, 13.7 - shoulderShift, 18.8, 15.6 - shoulderShift, 18.8,
          19.6);

    if (selected) {
      canvas.drawCircle(headCenter, 3.85, fill);
      final body = Path.from(shoulders)
        ..quadraticBezierTo(18.8, 20.3, 17.8, 20.3)
        ..lineTo(6.2, 20.3)
        ..quadraticBezierTo(5.2, 20.3, 5.2, 19.6)
        ..close();
      canvas.drawPath(body, fill);
    } else {
      canvas.drawCircle(headCenter, 3.55, stroke);
      canvas.drawPath(shoulders, stroke);
    }
  }

  @override
  bool shouldRepaint(_KomaNavIconPainter oldDelegate) {
    return oldDelegate.kind != kind ||
        oldDelegate.selected != selected ||
        oldDelegate.color != color ||
        oldDelegate.progress != progress;
  }
}
