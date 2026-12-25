import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import '../../services/koma_image_caches.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/koma_motion.dart';
import 'unfold_models.dart';
import 'unfold_panel_layout.dart';

/// Distinct Material 3 Expressive solid-colored graphic silhouettes used as
/// non-repetitive kinetic accents across Koma Unfold story slides.
enum UnfoldGraphicShapeKind {
  octagonGem,
  puffyDiamond,
  clover4Leaf,
  roundedShard,
  spark4Point,
}

/// Continuously animated, solid-colored M3 Expressive silhouette widget that
/// respects [isPaused] and system reduced-motion settings.
class UnfoldM3GraphicShape extends StatefulWidget {
  const UnfoldM3GraphicShape({
    super.key,
    required this.kind,
    required this.size,
    required this.colorStart,
    required this.colorEnd,
    this.isPaused = false,
    this.spinDuration = const Duration(seconds: 34),
    this.clockwise = true,
    this.enableSpin = true,
    this.enableSway = false,
    this.shadowColor,
  });

  final UnfoldGraphicShapeKind kind;
  final double size;
  final Color colorStart;
  final Color colorEnd;
  final bool isPaused;
  final Duration spinDuration;
  final bool clockwise;
  final bool enableSpin;
  final bool enableSway;
  final Color? shadowColor;

  @override
  State<UnfoldM3GraphicShape> createState() => _UnfoldM3GraphicShapeState();
}

class _UnfoldM3GraphicShapeState extends State<UnfoldM3GraphicShape>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.spinDuration,
    );
  }

  void _syncTicker() {
    final shouldRun =
        !widget.isPaused && !_reducedMotion && (widget.enableSpin || widget.enableSway);
    if (shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = KomaMotion.reducedOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(UnfoldM3GraphicShape oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPaused != oldWidget.isPaused ||
        widget.enableSpin != oldWidget.enableSpin ||
        widget.enableSway != oldWidget.enableSway) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = KomaMotion.reducedOf(context);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (BuildContext _, Widget? child) {
          final double t = reduced ? 0.0 : _controller.value;
          final double angle = widget.enableSpin
              ? (widget.clockwise ? 1.0 : -1.0) * t * math.pi * 2.0
              : (widget.enableSway ? math.sin(t * math.pi * 2.0) * 0.08 : 0.0);
          final double dy = widget.enableSway
              ? math.sin(t * math.pi * 2.0) * 7.0
              : 0.0;
          return Transform.translate(
            offset: Offset(0, dy),
            child: Transform.rotate(angle: angle, child: child),
          );
        },
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _M3GraphicShapePainter(
            kind: widget.kind,
            colorStart: widget.colorStart,
            colorEnd: widget.colorEnd,
            shadowColor: widget.shadowColor,
          ),
        ),
      ),
    );
  }
}

class _M3GraphicShapePainter extends CustomPainter {
  const _M3GraphicShapePainter({
    required this.kind,
    required this.colorStart,
    required this.colorEnd,
    this.shadowColor,
  });

  final UnfoldGraphicShapeKind kind;
  final Color colorStart;
  final Color colorEnd;
  final Color? shadowColor;

  Path _buildPath(Size size) {
    final double w = size.width;
    final double h = size.height;
    final Offset c = Offset(w / 2, h / 2);
    final double r = math.min(w, h) * 0.45;

    switch (kind) {
      case UnfoldGraphicShapeKind.octagonGem:
        return _roundedPolygon(c, r, 8, cornerFraction: 0.24);
      case UnfoldGraphicShapeKind.puffyDiamond:
        return _puffyDiamond(c, r);
      case UnfoldGraphicShapeKind.clover4Leaf:
        return _clover4Leaf(c, r);
      case UnfoldGraphicShapeKind.roundedShard:
        return _roundedPolygon(c, r, 3, cornerFraction: 0.30, rotation: -math.pi / 2 - 0.22);
      case UnfoldGraphicShapeKind.spark4Point:
        return _spark4Point(c, r);
    }
  }

  Path _roundedPolygon(
    Offset center,
    double radius,
    int sides, {
    double cornerFraction = 0.24,
    double rotation = math.pi / 8,
  }) {
    final List<Offset> verts = List<Offset>.generate(sides, (int i) {
      final double a = rotation + (i / sides) * math.pi * 2.0;
      return Offset(
        center.dx + radius * math.cos(a),
        center.dy + radius * math.sin(a),
      );
    });
    final Path path = Path();
    for (int i = 0; i < sides; i++) {
      final Offset prev = verts[(i - 1 + sides) % sides];
      final Offset curr = verts[i];
      final Offset next = verts[(i + 1) % sides];
      final Offset pStart = Offset.lerp(curr, prev, cornerFraction)!;
      final Offset pEnd = Offset.lerp(curr, next, cornerFraction)!;
      if (i == 0) {
        path.moveTo(pStart.dx, pStart.dy);
      } else {
        path.lineTo(pStart.dx, pStart.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, pEnd.dx, pEnd.dy);
    }
    path.close();
    return path;
  }

  Path _puffyDiamond(Offset c, double r) {
    final Path path = Path();
    path.moveTo(c.dx, c.dy - r);
    path.cubicTo(
      c.dx + r * 0.36,
      c.dy - r,
      c.dx + r * 0.50,
      c.dy - r * 0.50,
      c.dx + r,
      c.dy,
    );
    path.cubicTo(
      c.dx + r * 0.50,
      c.dy + r * 0.50,
      c.dx + r * 0.36,
      c.dy + r,
      c.dx,
      c.dy + r,
    );
    path.cubicTo(
      c.dx - r * 0.36,
      c.dy + r,
      c.dx - r * 0.50,
      c.dy + r * 0.50,
      c.dx - r,
      c.dy,
    );
    path.cubicTo(
      c.dx - r * 0.50,
      c.dy - r * 0.50,
      c.dx - r * 0.36,
      c.dy - r,
      c.dx,
      c.dy - r,
    );
    path.close();
    return path;
  }

  Path _clover4Leaf(Offset c, double r) {
    final double lobeOffset = r * 0.39;
    final double lobeRadius = r * 0.54;
    Path path = Path()
      ..addRect(Rect.fromCenter(center: c, width: r * 0.85, height: r * 0.85));
    for (final Offset delta in <Offset>[
      Offset(-lobeOffset, -lobeOffset),
      Offset(lobeOffset, -lobeOffset),
      Offset(-lobeOffset, lobeOffset),
      Offset(lobeOffset, lobeOffset),
    ]) {
      path = Path.combine(
        PathOperation.union,
        path,
        Path()..addOval(Rect.fromCircle(center: c + delta, radius: lobeRadius)),
      );
    }
    return path;
  }

  Path _spark4Point(Offset c, double r) {
    final Path path = Path();
    path.moveTo(c.dx, c.dy - r);
    path.cubicTo(c.dx + r * 0.10, c.dy - r * 0.32, c.dx + r * 0.32, c.dy - r * 0.10, c.dx + r, c.dy);
    path.cubicTo(c.dx + r * 0.32, c.dy + r * 0.10, c.dx + r * 0.10, c.dy + r * 0.32, c.dx, c.dy + r);
    path.cubicTo(c.dx - r * 0.10, c.dy + r * 0.32, c.dx - r * 0.32, c.dy + r * 0.10, c.dx - r, c.dy);
    path.cubicTo(c.dx - r * 0.32, c.dy - r * 0.10, c.dx - r * 0.10, c.dy - r * 0.32, c.dx, c.dy - r);
    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Path path = _buildPath(size);
    if (shadowColor != null) {
      canvas.drawShadow(path, shadowColor!, 18.0, false);
    }
    final Paint paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[colorStart, colorEnd],
      ).createShader(Offset.zero & size);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_M3GraphicShapePainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.colorStart != colorStart ||
      oldDelegate.colorEnd != colorEnd ||
      oldDelegate.shadowColor != shadowColor;
}

/// Bold Swiss neo-brutalist rotating `X` accent anchored along slide margins.
class UnfoldRotatingCross extends StatefulWidget {
  const UnfoldRotatingCross({
    super.key,
    required this.size,
    required this.color,
    this.isPaused = false,
    this.clockwise = true,
    this.duration = const Duration(seconds: 20),
  });

  final double size;
  final Color color;
  final bool isPaused;
  final bool clockwise;
  final Duration duration;

  @override
  State<UnfoldRotatingCross> createState() => _UnfoldRotatingCrossState();
}

class _UnfoldRotatingCrossState extends State<UnfoldRotatingCross>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
  }

  void _syncTicker() {
    if (!widget.isPaused && !_reducedMotion) {
      if (!_controller.isAnimating) _controller.repeat();
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = KomaMotion.reducedOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(UnfoldRotatingCross oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPaused != oldWidget.isPaused) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = KomaMotion.reducedOf(context);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (BuildContext _, Widget? child) {
          final double angle = reduced
              ? 0.0
              : (widget.clockwise ? 1.0 : -1.0) *
                  _controller.value *
                  math.pi *
                  2.0;
          return Transform.rotate(angle: angle, child: child);
        },
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _BoldCrossPainter(color: widget.color),
        ),
      ),
    );
  }
}

class _BoldCrossPainter extends CustomPainter {
  const _BoldCrossPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..color = color;
    final double barW = size.width * 0.26;
    final double barH = size.height * 0.88;
    final RRect rrect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: barW, height: barH),
      Radius.circular(barW / 2),
    );

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(math.pi / 4);
    canvas.drawRRect(rrect, paint);
    canvas.rotate(math.pi / 2);
    canvas.drawRRect(rrect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BoldCrossPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Bespoke concentric orbital vector crest rendered on Slide 5 (Reader Persona)
/// for each [PersonaType] — replacing raw emojis and white Obi headers.
class UnfoldPersonaCrest extends StatefulWidget {
  const UnfoldPersonaCrest({
    super.key,
    required this.type,
    required this.accentColor,
    required this.size,
    this.isPaused = false,
  });

  final PersonaType type;
  final Color accentColor;
  final double size;
  final bool isPaused;

  @override
  State<UnfoldPersonaCrest> createState() => _UnfoldPersonaCrestState();
}

class _UnfoldPersonaCrestState extends State<UnfoldPersonaCrest>
    with SingleTickerProviderStateMixin {
  late final AnimationController _orbit;

  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _orbit = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 26),
    );
  }

  void _syncTicker() {
    if (!widget.isPaused && !_reducedMotion) {
      if (!_orbit.isAnimating) _orbit.repeat();
    } else if (_orbit.isAnimating) {
      _orbit.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = KomaMotion.reducedOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(UnfoldPersonaCrest oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPaused != oldWidget.isPaused) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = KomaMotion.reducedOf(context);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _orbit,
        builder: (BuildContext _, Widget? _) {
          return CustomPaint(
            size: Size.square(widget.size),
            painter: _PersonaCrestPainter(
              type: widget.type,
              accent: widget.accentColor,
              phase: reduced ? 0.0 : _orbit.value * math.pi * 2.0,
            ),
          );
        },
      ),
    );
  }
}

class _PersonaCrestPainter extends CustomPainter {
  const _PersonaCrestPainter({
    required this.type,
    required this.accent,
    required this.phase,
  });

  final PersonaType type;
  final Color accent;
  final double phase;

  void _drawDashedCircle(
    Canvas canvas,
    Offset center,
    double radius,
    int dashes,
    Paint paint,
    double startAngle,
  ) {
    final double step = (math.pi * 2.0) / dashes;
    final double sweep = step * 0.45;
    final Rect rect = Rect.fromCircle(center: center, radius: radius);
    for (int i = 0; i < dashes; i++) {
      canvas.drawArc(rect, startAngle + i * step, sweep, false, paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = Offset(size.width / 2, size.height / 2);
    final double r = size.width / 2;

    // Outer counter-rotating dotted orbital track + satellite
    final Paint outerTrack = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = Colors.white.withValues(alpha: 0.24);
    _drawDashedCircle(canvas, c, r * 0.90, 28, outerTrack, -phase);

    final Offset outerSat = Offset(
      c.dx + r * 0.90 * math.cos(-phase),
      c.dy + r * 0.90 * math.sin(-phase),
    );
    canvas.drawCircle(
      outerSat,
      r * 0.038,
      Paint()..color = const Color(0xFFF5F2EA),
    );

    // Inner orbital track + accent satellite
    final Paint innerTrack = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = accent.withValues(alpha: 0.62);
    _drawDashedCircle(canvas, c, r * 0.70, 18, innerTrack, phase);

    final Offset innerSat = Offset(
      c.dx + r * 0.70 * math.cos(phase - math.pi / 2),
      c.dy + r * 0.70 * math.sin(phase - math.pi / 2),
    );
    canvas.drawCircle(innerSat, r * 0.045, Paint()..color = accent);

    // Central obsidian medallion disc
    canvas.drawCircle(c, r * 0.50, Paint()..color = const Color(0xFF0B0D17));

    // Bespoke crisp glyph per PersonaType
    final Paint glyphPaint = Paint()..color = const Color(0xFFF5F2EA);
    final double g = r * 0.27;
    switch (type) {
      case PersonaType.midnightBinger:
        // Crescent moon via Path.combine
        final Path outerMoon = Path()
          ..addOval(Rect.fromCircle(center: c, radius: g));
        final Path cutout = Path()
          ..addOval(
            Rect.fromCircle(
              center: Offset(c.dx + g * 0.42, c.dy - g * 0.22),
              radius: g * 0.84,
            ),
          );
        final Path crescent =
            Path.combine(PathOperation.difference, outerMoon, cutout);
        canvas.drawPath(crescent, glyphPaint);
        canvas.drawCircle(
          Offset(c.dx + g * 0.56, c.dy - g * 0.44),
          g * 0.12,
          Paint()..color = accent,
        );
        break;

      case PersonaType.theDevotee:
        // Precision diamond core + concentric halo
        final Path diamond = Path()
          ..moveTo(c.dx, c.dy - g)
          ..lineTo(c.dx + g * 0.76, c.dy)
          ..lineTo(c.dx, c.dy + g)
          ..lineTo(c.dx - g * 0.76, c.dy)
          ..close();
        canvas.drawPath(diamond, glyphPaint);
        canvas.drawCircle(c, g * 0.22, Paint()..color = accent);
        break;

      case PersonaType.theExplorer:
        // 4-point compass rose
        final Path compass = Path()
          ..moveTo(c.dx, c.dy - g * 1.12)
          ..lineTo(c.dx + g * 0.28, c.dy - g * 0.28)
          ..lineTo(c.dx + g * 1.12, c.dy)
          ..lineTo(c.dx + g * 0.28, c.dy + g * 0.28)
          ..lineTo(c.dx, c.dy + g * 1.12)
          ..lineTo(c.dx - g * 0.28, c.dy + g * 0.28)
          ..lineTo(c.dx - g * 1.12, c.dy)
          ..lineTo(c.dx - g * 0.28, c.dy - g * 0.28)
          ..close();
        canvas.drawPath(compass, glyphPaint);
        canvas.drawCircle(c, g * 0.20, Paint()..color = const Color(0xFF0B0D17));
        break;

      case PersonaType.theSpeedrunner:
        // Crisp geometric lightning bolt
        final Path bolt = Path()
          ..moveTo(c.dx + g * 0.16, c.dy - g * 1.05)
          ..lineTo(c.dx - g * 0.62, c.dy + g * 0.08)
          ..lineTo(c.dx - g * 0.04, c.dy + g * 0.08)
          ..lineTo(c.dx - g * 0.20, c.dy + g * 1.05)
          ..lineTo(c.dx + g * 0.62, c.dy - g * 0.08)
          ..lineTo(c.dx + g * 0.04, c.dy - g * 0.08)
          ..close();
        canvas.drawPath(bolt, glyphPaint);
        break;

      case PersonaType.theConsistentReader:
        // 12-tick rhythmic chronograph dial
        final Paint tickPaint = Paint()
          ..color = const Color(0xFFF5F2EA)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round;
        for (int i = 0; i < 12; i++) {
          final double a = (i / 12) * math.pi * 2.0;
          final double inner = i % 3 == 0 ? g * 0.56 : g * 0.72;
          canvas.drawLine(
            Offset(c.dx + inner * math.cos(a), c.dy + inner * math.sin(a)),
            Offset(c.dx + g * math.cos(a), c.dy + g * math.sin(a)),
            tickPaint,
          );
        }
        canvas.drawCircle(c, g * 0.24, Paint()..color = accent);
        break;
    }
  }

  @override
  bool shouldRepaint(_PersonaCrestPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.type != type ||
      oldDelegate.accent != accent;
}

/// Interactive 3D studio-lit 2:3 Tankobon cover spotlight for Slide 2
/// (`#1 Obsession`). Rises from 3D perspective into slow studio levitation and
/// responds smoothly to direct finger pan tilts.
class UnfoldSpotlightCover3D extends StatefulWidget {
  const UnfoldSpotlightCover3D({
    super.key,
    required this.coverUrl,
    required this.width,
    required this.height,
    this.isPaused = false,
  });

  final String coverUrl;
  final double width;
  final double height;
  final bool isPaused;

  @override
  State<UnfoldSpotlightCover3D> createState() => _UnfoldSpotlightCover3DState();
}

class _UnfoldSpotlightCover3DState extends State<UnfoldSpotlightCover3D>
    with TickerProviderStateMixin {
  late final AnimationController _entrance;
  late final AnimationController _ambient;
  Offset _dragTilt = Offset.zero;

  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 880),
    )..forward();
    _ambient = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5600),
    );
  }

  void _syncAmbientTicker() {
    if (!widget.isPaused && !_reducedMotion) {
      if (!_ambient.isAnimating) _ambient.repeat();
    } else if (_ambient.isAnimating) {
      _ambient.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = KomaMotion.reducedOf(context);
    _syncAmbientTicker();
  }

  @override
  void didUpdateWidget(UnfoldSpotlightCover3D oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPaused != oldWidget.isPaused) {
      _syncAmbientTicker();
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    _ambient.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = KomaMotion.reducedOf(context);
    return GestureDetector(
      onPanUpdate: (DragUpdateDetails details) {
        setState(() {
          _dragTilt = Offset(
            (_dragTilt.dx + details.delta.dx / 120).clamp(-1.0, 1.0),
            (_dragTilt.dy + details.delta.dy / 120).clamp(-1.0, 1.0),
          );
        });
      },
      onPanEnd: (_) => setState(() => _dragTilt = Offset.zero),
      onPanCancel: () => setState(() => _dragTilt = Offset.zero),
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[_entrance, _ambient]),
        builder: (BuildContext _, Widget? child) {
          final double enterT = reduced
              ? 1.0
              : KomaSpringCurves.expressiveDefaultSpatial
                  .transform(_entrance.value);
          final double ambAngle =
              reduced ? 0.0 : _ambient.value * math.pi * 2.0;
          final double floatY =
              reduced ? 0.0 : math.sin(ambAngle) * 5.5 * _entrance.value;

          final double rotY = (1.0 - enterT) * -0.18 +
              (reduced ? 0.0 : math.cos(ambAngle) * 0.065) +
              _dragTilt.dx * 0.22;
          final double rotX = (1.0 - enterT) * 0.24 +
              (reduced ? 0.0 : math.sin(ambAngle) * 0.04) -
              _dragTilt.dy * 0.20;

          final double scale = (0.86 + 0.14 * enterT).clamp(0.80, 1.08);
          final double opacity = _entrance.value.clamp(0.0, 1.0);

          final Matrix4 m = Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateX(rotX)
            ..rotateY(rotY);

          return Opacity(
            opacity: opacity,
            child: Transform.translate(
              offset: Offset(0, (1.0 - enterT) * 26.0 + floatY),
              child: Transform.scale(
                scale: scale,
                child: Transform(
                  alignment: Alignment.center,
                  transform: m,
                  child: child,
                ),
              ),
            ),
          );
        },
        child: UnfoldTankobonFrame(
          width: widget.width,
          height: widget.height,
          borderRadius: 16,
          borderColor: Colors.transparent,
          borderWidth: 0,
          child: widget.coverUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: widget.coverUrl,
                  cacheManager: KomaImageCaches.covers,
                  memCacheWidth: 320,
                  fit: BoxFit.cover,
                  errorWidget: (BuildContext _, String _, Object? _) =>
                      _placeholder(),
                )
              : _placeholder(),
        ),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      color: const Color(0xFF141724),
      child: const Center(
        child: Icon(
          Icons.menu_book_rounded,
          color: Colors.white30,
          size: 46,
        ),
      ),
    );
  }
}
