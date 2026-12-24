import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_theme.dart';

/// One clock for every shimmer on screen.
///
/// Each skeleton used to own an `AnimationController`, so a loading Home grid
/// ran dozens of independent tickers and every tick rebuilt a decorated
/// `Container` per skeleton. A single ref-counted ticker plus a repainting
/// painter turns that into one clock, one notification per frame, and paint
/// work only.
class ShimmerTicker with WidgetsBindingObserver {
  ShimmerTicker._() {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Lazily created on first use, when a binding is guaranteed to exist.
  static final ShimmerTicker instance = ShimmerTicker._();

  static const Duration _period = Duration(milliseconds: 1400);

  /// Sweep progress in `[0, 1)`, shared by every skeleton.
  final ValueNotifier<double> phase = ValueNotifier<double>(0);

  Ticker? _ticker;
  int _refs = 0;

  /// How many skeletons currently hold the clock (tests assert the ref count).
  @visibleForTesting
  int get registeredSkeletons => _refs;

  /// Registers one skeleton. The clock starts with the first one.
  void acquire() {
    _refs++;
    if (_refs == 1) _start();
  }

  /// Unregisters one skeleton. The clock stops with the last one, so an idle
  /// or offstage screen never keeps a frame callback alive.
  void release() {
    if (_refs == 0) return;
    _refs--;
    if (_refs == 0) _stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_refs > 0) _start();
    } else {
      _stopTicker();
    }
  }

  void _start() {
    if (_ticker != null) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    // A backgrounded app must not schedule frames; resume restarts us.
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _ticker = Ticker(_onTick)..start();
  }

  void _stop() {
    _stopTicker();
    phase.value = 0;
  }

  void _stopTicker() {
    _ticker?.dispose();
    _ticker = null;
  }

  void _onTick(Duration elapsed) {
    final micros = elapsed.inMicroseconds % _period.inMicroseconds;
    phase.value = micros / _period.inMicroseconds;
  }
}

/// Looping shimmer placeholder used while images and sections load.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius = 12,
    this.child,
  });

  final double? width;
  final double? height;
  final double borderRadius;
  final Widget? child;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox> {
  bool _registered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Only shimmer while this subtree may tick: an IndexedStack keeps the
    // other tabs mounted, and offstage skeletons must not keep the clock on.
    final active = TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (active && !_registered) {
      ShimmerTicker.instance.acquire();
      _registered = true;
    } else if (!active && _registered) {
      ShimmerTicker.instance.release();
      _registered = false;
    }
  }

  @override
  void dispose() {
    if (_registered) ShimmerTicker.instance.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final isAmoled = colors.background == Colors.black ||
        colors.background.toARGB32() == 0xFF000000;
    final baseColor = isLight
        ? const Color(0xFFE6E6EE)
        : (isAmoled ? const Color(0xFF000000) : colors.surface);
    final highlightBand = isLight
        ? const Color(0xB8FFFFFF)
        : (isAmoled ? const Color(0xFF2B2B36) : Colors.white.withValues(alpha: 0.13));

    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: baseColor,
            borderRadius: BorderRadius.circular(widget.borderRadius),
          ),
          child: CustomPaint(
            foregroundPainter: _ShimmerHighlightPainter(
              phase: ShimmerTicker.instance.phase,
              highlightColor: highlightBand,
              borderRadius: widget.borderRadius,
            ),
            child: SizedBox(
              width: widget.width,
              height: widget.height,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the moving highlight band over the skeleton's base box.
///
/// This is a painter, not an `AnimatedBuilder` around a decorated Container:
/// the shared phase repaints just this layer, and nothing in the widget tree
/// is rebuilt per frame.
class _ShimmerHighlightPainter extends CustomPainter {
  _ShimmerHighlightPainter({
    required this.phase,
    required this.highlightColor,
    required this.borderRadius,
  }) : super(repaint: phase);

  final ValueListenable<double> phase;
  final Color highlightColor;
  final double borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Sweep the highlight band from left to right.
    final shift = Curves.easeInOutSine.transform(phase.value) * 2.4 - 1.2;
    final rect = Offset.zero & size;
    final shader = LinearGradient(
      begin: Alignment(-1 + shift, -0.15),
      end: Alignment(1 + shift, 0.15),
      colors: [Colors.transparent, highlightColor, Colors.transparent],
      stops: const [0.24, 0.5, 0.76],
    ).createShader(rect);
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)),
    );
    canvas.drawRect(rect, Paint()..shader = shader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ShimmerHighlightPainter oldDelegate) =>
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.borderRadius != borderRadius;
}

/// Rectangular skeleton box.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius = 8,
    this.child,
  });

  final double? width;
  final double? height;
  final double borderRadius;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return ShimmerBox(
      width: width,
      height: height,
      borderRadius: borderRadius,
      child: child,
    );
  }
}

/// Rounded cover-shaped skeleton.
class SkeletonCover extends StatelessWidget {
  const SkeletonCover({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 14,
  });

  final double? width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ShimmerBox(
      width: width,
      height: height,
      borderRadius: borderRadius,
    );
  }
}

/// A single text-line skeleton bar.
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({super.key, this.width, this.height = 12});

  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ShimmerBox(width: width, height: height, borderRadius: height / 2);
  }
}
