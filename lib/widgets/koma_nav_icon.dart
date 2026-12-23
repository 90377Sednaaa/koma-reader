import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Custom vector destinations shared across phone `PillNavBar` and tablet
/// `NavigationRail`.
enum KomaNavIconKind { home, library, updates, profile }

/// Keyframe entry normalized on `[0, 1]` over an element's animation duration.
class _Kf {
  const _Kf(this.t, this.v);
  final double t;
  final double v;
}

/// Evaluates a CSS keyframe track with per-segment [curve] and optional delay
/// against elapsed time [elapsedMs].
double _sampleTrack(
  double elapsedMs,
  double delayMs,
  double durationMs,
  Curve curve,
  List<_Kf> frames,
) {
  if (frames.isEmpty) return 0.0;
  if (elapsedMs <= delayMs) return frames.first.v;
  final raw = (elapsedMs - delayMs) / durationMs;
  if (raw >= 1.0) return frames.last.v;

  for (var i = 0; i < frames.length - 1; i++) {
    final a = frames[i];
    final b = frames[i + 1];
    if (raw <= b.t) {
      final span = b.t - a.t;
      final localT = span <= 0 ? 1.0 : ((raw - a.t) / span).clamp(0.0, 1.0);
      final eased = curve.transform(localT);
      return a.v + (b.v - a.v) * eased;
    }
  }
  return frames.last.v;
}

/// Optimized 24×24 frameless duotone custom vector navigation icon matching the
/// Koma App Shell & Custom Animated Icon Audit Studio spec.
///
/// Painted directly via [CustomPainter] (zero SVG XML parsing or asset I/O,
/// zero continuous tickers at rest). Strictly honors
/// [MediaQuery.maybeDisableAnimationsOf].
class KomaNavIcon extends StatefulWidget {
  const KomaNavIcon({
    super.key,
    required this.kind,
    required this.selected,
    required this.color,
    this.size = 22.0,
    this.knockoutColor,
    this.replayTick = 0,
  });

  final KomaNavIconKind kind;
  final bool selected;
  final Color color;
  final double size;

  /// Surface tint used for the Library bookmark notch and center-spine rule so
  /// they cut cleanly into the active icon fill across Dark, AMOLED, and Light.
  final Color? knockoutColor;

  /// Increment to replay the selection animation even while already [selected].
  final int replayTick;

  /// Total timeline duration matching the studio's longest track + delay.
  static int durationMsFor(KomaNavIconKind kind) => switch (kind) {
        KomaNavIconKind.home => 460,
        KomaNavIconKind.library => 495,
        KomaNavIconKind.updates => 560,
        KomaNavIconKind.profile => 475,
      };

  @override
  State<KomaNavIcon> createState() => _KomaNavIconState();
}

class _KomaNavIconState extends State<KomaNavIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: KomaNavIcon.durationMsFor(widget.kind)),
    value: widget.selected ? 1.0 : 0.0,
  );

  void _triggerOrSnap() {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.stop();
      _controller.value = 1.0;
    } else {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void didUpdateWidget(KomaNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _controller.duration =
          Duration(milliseconds: KomaNavIcon.durationMsFor(widget.kind));
    }
    if (widget.selected &&
        (!oldWidget.selected || widget.replayTick != oldWidget.replayTick)) {
      _triggerOrSnap();
    } else if (!widget.selected && oldWidget.selected) {
      _controller.stop();
      _controller.value = 0.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final knockout =
        widget.knockoutColor ?? Theme.of(context).colorScheme.surface;
    final totalMs = KomaNavIcon.durationMsFor(widget.kind).toDouble();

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
              knockoutColor: knockout,
              progress: _controller.value,
              totalMs: totalMs,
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
    required this.knockoutColor,
    required this.progress,
    required this.totalMs,
  });

  final KomaNavIconKind kind;
  final bool selected;
  final Color color;
  final Color knockoutColor;
  final double progress;
  final double totalMs;

  // Exact Koma / M3 Expressive cubic-bezier curves from the audit studio.
  static const Curve _easeSpring = Cubic(0.34, 1.56, 0.64, 1.0);
  static const Curve _easeSpringSoft = Cubic(0.22, 1.32, 0.36, 1.0);
  static const Curve _easePill = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve _easePendulum = Cubic(0.45, 0.05, 0.55, 0.95);
  static const Curve _easeWave = Cubic(0.16, 1.0, 0.3, 1.0);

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

    final elapsedMs = (selected && progress < 1.0) ? progress * totalMs : totalMs;

    switch (kind) {
      case KomaNavIconKind.home:
        _paintHome(canvas, stroke, elapsedMs);
      case KomaNavIconKind.library:
        _paintLibrary(canvas, stroke, elapsedMs);
      case KomaNavIconKind.updates:
        _paintUpdates(canvas, stroke, elapsedMs);
      case KomaNavIconKind.profile:
        _paintProfile(canvas, stroke, elapsedMs);
    }

    canvas.restore();
  }

  // ------------------------------------------------------------------- Home

  static final Path _homeBodyFill = Path()
    ..moveTo(5.5, 9.6)
    ..lineTo(12.0, 4.35)
    ..lineTo(18.5, 9.6)
    ..lineTo(18.5, 18.3)
    ..arcToPoint(const Offset(16.3, 20.5),
        radius: const Radius.circular(2.2), clockwise: true)
    ..lineTo(7.7, 20.5)
    ..arcToPoint(const Offset(5.5, 18.3),
        radius: const Radius.circular(2.2), clockwise: true)
    ..close();

  static final Path _homeBodyStroke = Path()
    ..moveTo(5.5, 9.6)
    ..lineTo(5.5, 18.3)
    ..arcToPoint(const Offset(7.7, 20.5),
        radius: const Radius.circular(2.2), clockwise: false)
    ..lineTo(16.3, 20.5)
    ..arcToPoint(const Offset(18.5, 18.3),
        radius: const Radius.circular(2.2), clockwise: false)
    ..lineTo(18.5, 9.6);

  static final Path _homeRoof = Path()
    ..moveTo(3.2, 10.6)
    ..cubicTo(5.9, 8.9, 9.1, 6.1, 11.05, 4.35)
    ..cubicTo(11.58, 3.88, 12.42, 3.88, 12.95, 4.35)
    ..cubicTo(14.9, 6.1, 18.1, 8.9, 20.8, 10.6);

  static final Path _homeDoorOpen = Path()
    ..moveTo(9.75, 20.5)
    ..lineTo(9.75, 15.9)
    ..arcToPoint(const Offset(14.25, 15.9),
        radius: const Radius.circular(2.25), clockwise: true)
    ..lineTo(14.25, 20.5);

  static final Path _homeDoorClosed = Path.from(_homeDoorOpen)..close();

  void _paintHome(Canvas canvas, Paint stroke, double ms) {
    final animating = selected && ms < totalMs;

    // Body (origin 12, 20.6 · 460ms · ease-pill)
    final bodyTy = animating
        ? _sampleTrack(ms, 0, 460, _easePill, const [
            _Kf(0, 0), _Kf(0.18, 1.1), _Kf(0.48, -0.6), _Kf(0.76, 0.25), _Kf(1, 0),
          ])
        : 0.0;
    final bodySx = animating
        ? _sampleTrack(ms, 0, 460, _easePill, const [
            _Kf(0, 1), _Kf(0.18, 1.04), _Kf(0.48, 0.985), _Kf(0.76, 1.01), _Kf(1, 1),
          ])
        : 1.0;
    final bodySy = animating
        ? _sampleTrack(ms, 0, 460, _easePill, const [
            _Kf(0, 1), _Kf(0.18, 0.94), _Kf(0.48, 1.02), _Kf(0.76, 0.99), _Kf(1, 1),
          ])
        : 1.0;

    canvas.save();
    canvas.translate(12.0, 20.6 + bodyTy);
    canvas.scale(bodySx, bodySy);
    canvas.translate(-12.0, -20.6);
    if (selected) {
      final duotone = Paint()
        ..color = color.withValues(alpha: 0.24)
        ..style = PaintingStyle.fill;
      canvas.drawPath(_homeBodyFill, duotone);
    }
    canvas.drawPath(_homeBodyStroke, stroke);
    canvas.restore();

    // Roof (origin 12, 7.5 · 460ms · ease-spring)
    final roofTy = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 0), _Kf(0.18, 1.0), _Kf(0.44, -2.3), _Kf(0.70, 0.45), _Kf(1, 0),
          ])
        : 0.0;
    final roofSx = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 1), _Kf(0.18, 1.02), _Kf(0.44, 1.04), _Kf(0.70, 0.99), _Kf(1, 1),
          ])
        : 1.0;
    final roofSy = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 1), _Kf(0.18, 0.97), _Kf(0.44, 1.02), _Kf(0.70, 0.99), _Kf(1, 1),
          ])
        : 1.0;

    canvas.save();
    canvas.translate(12.0, 7.5 + roofTy);
    canvas.scale(roofSx, roofSy);
    canvas.translate(-12.0, -7.5);
    canvas.drawPath(_homeRoof, stroke);
    canvas.restore();

    // Door (origin 12, 20.6 · 380ms + 65ms delay · ease-spring-soft)
    final doorOp = animating
        ? _sampleTrack(ms, 65, 380, _easeSpringSoft, const [
            _Kf(0, 0.35), _Kf(0.58, 1), _Kf(0.82, 1), _Kf(1, 1),
          ]).clamp(0.0, 1.0)
        : 1.0;
    final doorSx = animating
        ? _sampleTrack(ms, 65, 380, _easeSpringSoft, const [
            _Kf(0, 0.65), _Kf(0.58, 1.08), _Kf(0.82, 0.98), _Kf(1, 1),
          ])
        : 1.0;
    final doorSy = animating
        ? _sampleTrack(ms, 65, 380, _easeSpringSoft, const [
            _Kf(0, 0.35), _Kf(0.58, 1.1), _Kf(0.82, 0.97), _Kf(1, 1),
          ])
        : 1.0;

    canvas.save();
    canvas.translate(12.0, 20.6);
    canvas.scale(doorSx, doorSy);
    canvas.translate(-12.0, -20.6);
    if (selected) {
      final doorColor = color.withValues(alpha: doorOp);
      final doorFill = Paint()
        ..color = doorColor
        ..style = PaintingStyle.fill;
      final doorStroke = Paint()
        ..color = doorColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(_homeDoorClosed, doorFill);
      canvas.drawPath(_homeDoorClosed, doorStroke);
    } else {
      canvas.drawPath(_homeDoorOpen, stroke);
    }
    canvas.restore();
  }

  // ---------------------------------------------------------------- Library

  static final Path _libShelf = Path()
    ..moveTo(3.0, 20.0)
    ..lineTo(21.0, 20.0);

  static final Path _libBook1Open = Path()
    ..moveTo(3.5, 20.0)
    ..lineTo(3.5, 7.3)
    ..cubicTo(3.5, 6.7, 3.95, 6.25, 4.55, 6.25)
    ..lineTo(6.55, 6.25)
    ..cubicTo(7.15, 6.25, 7.6, 6.7, 7.6, 7.3)
    ..lineTo(7.6, 20.0);
  static final Path _libBook1Closed = Path.from(_libBook1Open)..close();
  static final Path _libBook1Band = Path()
    ..moveTo(3.5, 15.9)
    ..lineTo(7.6, 15.9);

  static final Path _libBook2Open = Path()
    ..moveTo(7.6, 20.0)
    ..lineTo(7.6, 4.85)
    ..cubicTo(7.6, 4.25, 8.05, 3.8, 8.65, 3.8)
    ..lineTo(11.15, 3.8)
    ..cubicTo(11.75, 3.8, 12.2, 4.25, 12.2, 4.85)
    ..lineTo(12.2, 20.0);
  static final Path _libBook2Closed = Path.from(_libBook2Open)..close();
  static final Path _libBook2BandInactive = Path()
    ..moveTo(7.6, 15.9)
    ..lineTo(12.2, 15.9);
  static final Path _libBook2BandActive = Path()
    ..moveTo(8.75, 15.9)
    ..lineTo(11.05, 15.9);

  static final Path _libBookmarkInactive = Path()
    ..moveTo(9.2, 3.8)
    ..lineTo(9.2, 8.5)
    ..lineTo(9.9, 7.7)
    ..lineTo(10.6, 8.5)
    ..lineTo(10.6, 3.8);
  static final Path _libBookmarkActive = Path()
    ..moveTo(9.05, 3.75)
    ..lineTo(9.05, 9.0)
    ..lineTo(9.9, 7.95)
    ..lineTo(10.75, 9.0)
    ..lineTo(10.75, 3.75)
    ..close();

  static final Path _libBook3Open = Path()
    ..moveTo(13.3, 20.0)
    ..lineTo(15.85, 7.0)
    ..cubicTo(15.96, 6.52, 16.36, 6.2, 16.84, 6.2)
    ..lineTo(18.95, 6.2)
    ..cubicTo(19.52, 6.2, 19.95, 6.72, 19.83, 7.28)
    ..lineTo(17.25, 20.0);
  static final Path _libBook3Closed = Path.from(_libBook3Open)..close();
  static final Path _libBook3Band = Path()
    ..moveTo(14.15, 15.9)
    ..lineTo(18.1, 15.9);

  void _paintLibrary(Canvas canvas, Paint stroke, double ms) {
    final animating = selected && ms < totalMs;
    final duotone = Paint()
      ..color = color.withValues(alpha: 0.24)
      ..style = PaintingStyle.fill;

    // Shelf (origin 12, 20 · 320ms · ease-pill)
    final shelfSx = animating
        ? _sampleTrack(ms, 0, 320, _easePill, const [
            _Kf(0, 0.92), _Kf(0.60, 1.02), _Kf(1, 1.0),
          ])
        : 1.0;
    canvas.save();
    canvas.translate(12.0, 20.0);
    canvas.scale(shelfSx, 1.0);
    canvas.translate(-12.0, -20.0);
    canvas.drawPath(_libShelf, stroke);
    canvas.restore();

    // Book 1 (origin 5.6, 20 · 380ms · ease-spring-soft)
    final b1Ty = animating
        ? _sampleTrack(ms, 0, 380, _easeSpringSoft, const [
            _Kf(0, 0), _Kf(0.20, 0.6), _Kf(0.50, -2.0), _Kf(0.78, 0.3), _Kf(1, 0),
          ])
        : 0.0;
    final b1Sx = animating
        ? _sampleTrack(ms, 0, 380, _easeSpringSoft, const [
            _Kf(0, 1), _Kf(0.20, 1.05), _Kf(0.50, 0.96), _Kf(0.78, 1.02), _Kf(1, 1),
          ])
        : 1.0;
    final b1Sy = animating
        ? _sampleTrack(ms, 0, 380, _easeSpringSoft, const [
            _Kf(0, 1), _Kf(0.20, 0.93), _Kf(0.50, 1.04), _Kf(0.78, 0.98), _Kf(1, 1),
          ])
        : 1.0;
    canvas.save();
    canvas.translate(5.6, 20.0 + b1Ty);
    canvas.scale(b1Sx, b1Sy);
    canvas.translate(-5.6, -20.0);
    if (selected) {
      canvas.drawPath(_libBook1Closed, duotone);
      canvas.drawPath(_libBook1Closed, stroke);
    } else {
      canvas.drawPath(_libBook1Open, stroke);
    }
    canvas.drawPath(_libBook1Band, stroke);
    canvas.restore();

    // Book 2 (origin 9.7, 20 · 400ms + 45ms delay · ease-spring)
    final b2Ty = animating
        ? _sampleTrack(ms, 45, 400, _easeSpring, const [
            _Kf(0, 0), _Kf(0.20, 0.8), _Kf(0.52, -2.6), _Kf(0.80, 0.35), _Kf(1, 0),
          ])
        : 0.0;
    final b2Sx = animating
        ? _sampleTrack(ms, 45, 400, _easeSpring, const [
            _Kf(0, 1), _Kf(0.20, 1.05), _Kf(0.52, 0.96), _Kf(0.80, 1.02), _Kf(1, 1),
          ])
        : 1.0;
    final b2Sy = animating
        ? _sampleTrack(ms, 45, 400, _easeSpring, const [
            _Kf(0, 1), _Kf(0.20, 0.92), _Kf(0.52, 1.05), _Kf(0.80, 0.98), _Kf(1, 1),
          ])
        : 1.0;
    canvas.save();
    canvas.translate(9.7, 20.0 + b2Ty);
    canvas.scale(b2Sx, b2Sy);
    canvas.translate(-9.7, -20.0);
    if (selected) {
      final solidFill = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      canvas.drawPath(_libBook2Closed, solidFill);
      canvas.drawPath(_libBook2Closed, stroke);
      final knockoutStroke = Paint()
        ..color = knockoutColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.55
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(_libBook2BandActive, knockoutStroke);
    } else {
      canvas.drawPath(_libBook2Open, stroke);
      canvas.drawPath(_libBook2BandInactive, stroke);
    }
    canvas.restore();

    // Bookmark (origin 9.7, 3.8 · 360ms + 115ms delay · ease-spring-soft)
    final bmOp = animating
        ? _sampleTrack(ms, 115, 360, _easeSpringSoft, const [
            _Kf(0, 0.2), _Kf(0.65, 1), _Kf(1, 1),
          ]).clamp(0.0, 1.0)
        : 1.0;
    final bmSy = animating
        ? _sampleTrack(ms, 115, 360, _easeSpringSoft, const [
            _Kf(0, 0.35), _Kf(0.65, 1.16), _Kf(1, 1),
          ])
        : 1.0;
    canvas.save();
    canvas.translate(9.7, 3.8);
    canvas.scale(1.0, bmSy);
    canvas.translate(-9.7, -3.8);
    if (selected) {
      final bmFill = Paint()
        ..color = knockoutColor.withValues(alpha: bmOp)
        ..style = PaintingStyle.fill;
      canvas.drawPath(_libBookmarkActive, bmFill);
    } else {
      final bmStroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(_libBookmarkInactive, bmStroke);
    }
    canvas.restore();

    // Book 3 (origin 15, 20 · 420ms + 75ms delay · ease-spring)
    final b3Deg = animating
        ? _sampleTrack(ms, 75, 420, _easeSpring, const [
            _Kf(0, 0), _Kf(0.24, 7), _Kf(0.58, -7.5), _Kf(0.82, 2.5), _Kf(1, 0),
          ])
        : 0.0;
    final b3Ty = animating
        ? _sampleTrack(ms, 75, 420, _easeSpring, const [
            _Kf(0, 0), _Kf(0.24, 0.3), _Kf(0.58, -1.2), _Kf(0.82, 0.15), _Kf(1, 0),
          ])
        : 0.0;
    canvas.save();
    canvas.translate(15.0, 20.0 + b3Ty);
    canvas.rotate(b3Deg * math.pi / 180.0);
    canvas.translate(-15.0, -20.0);
    if (selected) {
      canvas.drawPath(_libBook3Closed, duotone);
      canvas.drawPath(_libBook3Closed, stroke);
    } else {
      canvas.drawPath(_libBook3Open, stroke);
    }
    canvas.drawPath(_libBook3Band, stroke);
    canvas.restore();
  }

  // ---------------------------------------------------------------- Updates

  static final Path _updWaveLeft = Path()
    ..moveTo(5.05, 5.85)
    ..arcToPoint(const Offset(3.82, 9.65),
        radius: const Radius.circular(8.2), clockwise: false);

  static final Path _updWaveRight = Path()
    ..moveTo(18.95, 5.85)
    ..arcToPoint(const Offset(20.18, 9.65),
        radius: const Radius.circular(8.2), clockwise: true);

  static final Path _updClapper = Path()
    ..moveTo(9.65, 19.0)
    ..arcToPoint(const Offset(14.35, 19.0),
        radius: const Radius.circular(2.4), clockwise: false);

  static final Path _updBellStem = Path()
    ..moveTo(12.0, 3.1)
    ..lineTo(12.0, 4.55);

  static final Path _updBellBody = Path()
    ..moveTo(12.0, 4.55)
    ..cubicTo(8.75, 4.55, 6.85, 6.9, 6.85, 10.1)
    ..lineTo(6.85, 12.45)
    ..cubicTo(6.85, 14.15, 6.08, 15.55, 5.25, 16.45)
    ..lineTo(18.75, 16.45)
    ..cubicTo(17.92, 15.55, 17.15, 14.15, 17.15, 12.45)
    ..lineTo(17.15, 10.1)
    ..cubicTo(17.15, 6.9, 15.25, 4.55, 12.0, 4.55)
    ..close();

  void _paintUpdates(Canvas canvas, Paint stroke, double ms) {
    final animating = selected && ms < totalMs;

    // Left chime wave (origin 5, 8 · 440ms + 80ms delay · ease-wave)
    final wlOp = animating
        ? _sampleTrack(ms, 80, 440, _easeWave, const [
            _Kf(0, 0.25), _Kf(0.35, 1.0), _Kf(1, 0.9),
          ]).clamp(0.0, 1.0)
        : (selected ? 0.92 : 1.0);
    final wlTx = animating
        ? _sampleTrack(ms, 80, 440, _easeWave, const [
            _Kf(0, 0.7), _Kf(0.35, -1.1), _Kf(1, 0),
          ])
        : 0.0;
    final wlTy = animating
        ? _sampleTrack(ms, 80, 440, _easeWave, const [
            _Kf(0, 0), _Kf(0.35, -0.3), _Kf(1, 0),
          ])
        : 0.0;
    final wlS = animating
        ? _sampleTrack(ms, 80, 440, _easeWave, const [
            _Kf(0, 0.72), _Kf(0.35, 1.12), _Kf(1, 1.0),
          ])
        : 1.0;

    canvas.save();
    canvas.translate(5.0 + wlTx, 8.0 + wlTy);
    canvas.scale(wlS, wlS);
    canvas.translate(-5.0, -8.0);
    final wlStroke = Paint()
      ..color = color.withValues(alpha: wlOp)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_updWaveLeft, wlStroke);
    canvas.restore();

    // Right chime wave (origin 19, 8 · 440ms + 105ms delay · ease-wave)
    final wrOp = animating
        ? _sampleTrack(ms, 105, 440, _easeWave, const [
            _Kf(0, 0.25), _Kf(0.35, 1.0), _Kf(1, 0.9),
          ]).clamp(0.0, 1.0)
        : (selected ? 0.92 : 1.0);
    final wrTx = animating
        ? _sampleTrack(ms, 105, 440, _easeWave, const [
            _Kf(0, -0.7), _Kf(0.35, 1.1), _Kf(1, 0),
          ])
        : 0.0;
    final wrTy = animating
        ? _sampleTrack(ms, 105, 440, _easeWave, const [
            _Kf(0, 0), _Kf(0.35, -0.3), _Kf(1, 0),
          ])
        : 0.0;
    final wrS = animating
        ? _sampleTrack(ms, 105, 440, _easeWave, const [
            _Kf(0, 0.72), _Kf(0.35, 1.12), _Kf(1, 1.0),
          ])
        : 1.0;

    canvas.save();
    canvas.translate(19.0 + wrTx, 8.0 + wrTy);
    canvas.scale(wrS, wrS);
    canvas.translate(-19.0, -8.0);
    final wrStroke = Paint()
      ..color = color.withValues(alpha: wrOp)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_updWaveRight, wrStroke);
    canvas.restore();

    // Clapper lag (origin 12, 4 · 520ms + 40ms delay · ease-pendulum)
    final cTx = animating
        ? _sampleTrack(ms, 40, 520, _easePendulum, const [
            _Kf(0, 0), _Kf(0.16, -0.55), _Kf(0.36, 0.5), _Kf(0.58, -0.3),
            _Kf(0.80, 0.18), _Kf(1, 0),
          ])
        : 0.0;
    final cDeg = animating
        ? _sampleTrack(ms, 40, 520, _easePendulum, const [
            _Kf(0, 0), _Kf(0.16, -19), _Kf(0.36, 16), _Kf(0.58, -10),
            _Kf(0.80, 5), _Kf(1, 0),
          ])
        : 0.0;

    canvas.save();
    canvas.translate(12.0 + cTx, 4.0);
    canvas.rotate(cDeg * math.pi / 180.0);
    canvas.translate(-12.0, -4.0);
    if (selected) {
      final solidFill = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      canvas.drawPath(_updClapper, solidFill);
    }
    canvas.drawPath(_updClapper, stroke);
    canvas.restore();

    // Bell body pendulum (origin 12, 4 · 520ms · ease-pendulum)
    final bDeg = animating
        ? _sampleTrack(ms, 0, 520, _easePendulum, const [
            _Kf(0, 0), _Kf(0.16, -14), _Kf(0.36, 12), _Kf(0.58, -7),
            _Kf(0.80, 4), _Kf(1, 0),
          ])
        : 0.0;

    canvas.save();
    canvas.translate(12.0, 4.0);
    canvas.rotate(bDeg * math.pi / 180.0);
    canvas.translate(-12.0, -4.0);
    canvas.drawPath(_updBellStem, stroke);
    if (selected) {
      final duotone = Paint()
        ..color = color.withValues(alpha: 0.24)
        ..style = PaintingStyle.fill;
      canvas.drawPath(_updBellBody, duotone);
    }
    canvas.drawPath(_updBellBody, stroke);
    canvas.restore();
  }

  // ---------------------------------------------------------------- Profile

  static final Path _profBody = Path()
    ..moveTo(4.5, 19.45)
    ..cubicTo(4.5, 15.9, 7.6, 14.2, 12.0, 14.2)
    ..cubicTo(16.4, 14.2, 19.5, 15.9, 19.5, 19.45)
    ..cubicTo(19.5, 20.08, 19.0, 20.5, 18.35, 20.5)
    ..lineTo(5.65, 20.5)
    ..cubicTo(5.0, 20.5, 4.5, 20.08, 4.5, 19.45)
    ..close();

  void _paintProfile(Canvas canvas, Paint stroke, double ms) {
    final animating = selected && ms < totalMs;
    final duotone = Paint()
      ..color = color.withValues(alpha: 0.24)
      ..style = PaintingStyle.fill;

    // Head nod (origin 12, 8.1 · 460ms · ease-spring)
    final hTy = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 0), _Kf(0.18, 0.9), _Kf(0.52, -1.8), _Kf(0.78, 0.3), _Kf(1, 0),
          ])
        : 0.0;
    final hSx = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 1), _Kf(0.18, 0.94), _Kf(0.52, 1.07), _Kf(0.78, 0.99), _Kf(1, 1),
          ])
        : 1.0;
    final hSy = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 1), _Kf(0.18, 0.91), _Kf(0.52, 1.09), _Kf(0.78, 0.99), _Kf(1, 1),
          ])
        : 1.0;
    final hDeg = animating
        ? _sampleTrack(ms, 0, 460, _easeSpring, const [
            _Kf(0, 0), _Kf(0.18, -3.5), _Kf(0.52, 5.0), _Kf(0.78, -1.5), _Kf(1, 0),
          ])
        : 0.0;

    canvas.save();
    canvas.translate(12.0, 8.1 + hTy);
    canvas.rotate(hDeg * math.pi / 180.0);
    canvas.scale(hSx, hSy);
    canvas.translate(-12.0, -8.1);
    if (selected) {
      canvas.drawCircle(const Offset(12.0, 8.1), 3.45, duotone);
    }
    canvas.drawCircle(const Offset(12.0, 8.1), 3.45, stroke);
    canvas.restore();

    // Shoulders breathe (origin 12, 20.4 · 440ms + 35ms delay · ease-spring-soft)
    final bTy = animating
        ? _sampleTrack(ms, 35, 440, _easeSpringSoft, const [
            _Kf(0, 0), _Kf(0.20, 0.7), _Kf(0.56, -0.9), _Kf(1, 0),
          ])
        : 0.0;
    final bSx = animating
        ? _sampleTrack(ms, 35, 440, _easeSpringSoft, const [
            _Kf(0, 1), _Kf(0.20, 1.04), _Kf(0.56, 0.985), _Kf(1, 1),
          ])
        : 1.0;
    final bSy = animating
        ? _sampleTrack(ms, 35, 440, _easeSpringSoft, const [
            _Kf(0, 1), _Kf(0.20, 0.94), _Kf(0.56, 1.04), _Kf(1, 1),
          ])
        : 1.0;

    canvas.save();
    canvas.translate(12.0, 20.4 + bTy);
    canvas.scale(bSx, bSy);
    canvas.translate(-12.0, -20.4);
    if (selected) {
      canvas.drawPath(_profBody, duotone);
    }
    canvas.drawPath(_profBody, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KomaNavIconPainter oldDelegate) {
    return oldDelegate.kind != kind ||
        oldDelegate.selected != selected ||
        oldDelegate.color != color ||
        oldDelegate.knockoutColor != knockoutColor ||
        oldDelegate.progress != progress;
  }
}
