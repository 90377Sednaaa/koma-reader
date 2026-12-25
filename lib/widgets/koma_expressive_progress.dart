import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Shared Material 3 Expressive progress indicator defaults.
abstract final class KomaExpressiveProgressDefaults {
  /// Default circular indicator diameter (M3 Expressive standard = 40dp).
  static const double circularSize = 40.0;

  /// Default circular stroke width at standard size.
  static const double circularStrokeWidth = 4.0;

  /// Default gap between the active indicator and inactive track.
  static const double trackGapSize = 4.0;

  /// Default linear indicator track thickness.
  static const double linearMinHeight = 4.0;

  /// Default circular stop indicator diameter at the trailing end of
  /// determinate linear tracks (M3 Expressive = 4dp).
  static const double linearStopIndicatorSize = 4.0;

  /// Default linear wave peak amplitude (distance from center line to peak).
  static const double linearWaveAmplitude = 2.6;

  /// Default wavelength for determinate linear wavy indicators (M3 = 40dp).
  static const double linearDeterminateWavelength = 40.0;

  /// Default wavelength for indeterminate linear wavy indicators (M3 = 20dp).
  static const double linearIndeterminateWavelength = 22.0;

  /// M3 Expressive amplitude curve: full wave in mid-progress, smoothly
  /// flattening to 0 at 0% and 100% so endpoints stay crisp.
  static double defaultDeterminateAmplitude(double progress) {
    final p = progress.clamp(0.0, 1.0);
    if (p <= 0.02 || p >= 0.98) return 0.0;
    if (p < 0.12) return ((p - 0.02) / 0.10).clamp(0.0, 1.0);
    if (p > 0.88) return ((0.98 - p) / 0.10).clamp(0.0, 1.0);
    return 1.0;
  }
}

/// Reusable Material 3 Expressive circular progress indicator supporting both
/// **wavy** (default) and **flat** styles, indeterminate and determinate modes,
/// rounded stroke caps, and M3 track gap separation.
class KomaCircularProgressIndicator extends StatefulWidget {
  const KomaCircularProgressIndicator({
    super.key,
    this.value,
    this.wavy = true,
    this.size,
    this.strokeWidth,
    this.color,
    this.trackColor,
    this.gapSize,
    this.amplitude,
    this.wavelength,
    this.showTrack,
    this.semanticsLabel,
  });

  /// Progress in `[0.0, 1.0]`, or `null` for an indeterminate spinner.
  final double? value;

  /// Whether the active indicator renders as an M3 Expressive wavy arc.
  final bool wavy;

  /// Optional explicit diameter; when omitted, adapts to tight parent
  /// constraints or falls back to [KomaExpressiveProgressDefaults.circularSize].
  final double? size;

  /// Stroke width of the indicator and track. Auto-scales with size if null.
  final double? strokeWidth;

  /// Active indicator color. Defaults to `context.komaColors.primary`.
  final Color? color;

  /// Inactive track color. Defaults to `color.withValues(alpha: 0.18)`.
  final Color? trackColor;

  /// Visual gap between active arc ends and the inactive track arc.
  final double? gapSize;

  /// Optional fixed wave amplitude in logical pixels. When null, scales cleanly
  /// with diameter and flattens smoothly at 0% and 100% progress.
  final double? amplitude;

  /// Optional wavelength in logical pixels along the circumference.
  final double? wavelength;

  /// Whether to draw the inactive track arc. Defaults to `true` for determinate
  /// indicators and `false` for indeterminate spinners.
  final bool? showTrack;

  final String? semanticsLabel;

  @override
  State<KomaCircularProgressIndicator> createState() =>
      _KomaCircularProgressIndicatorState();
}

class _KomaCircularProgressIndicatorState
    extends State<KomaCircularProgressIndicator>
    with TickerProviderStateMixin {
  late final AnimationController _spinController;
  late final AnimationController _waveController;
  late final AnimationController _valueController;

  double _valueFrom = 0.0;
  double _valueTo = 0.0;

  bool get _isIndeterminate => widget.value == null;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _valueTo = (widget.value ?? 0.0).clamp(0.0, 1.0);
    _valueFrom = _valueTo;
    _valueController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 1.0,
    );
    _syncAnimations();
  }

  @override
  void didUpdateWidget(KomaCircularProgressIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != null) {
      final next = widget.value!.clamp(0.0, 1.0);
      if ((next - _valueTo).abs() > 0.001) {
        _valueFrom = _currentValue;
        _valueTo = next;
        _valueController
          ..value = 0.0
          ..forward();
      }
    }
    _syncAnimations();
  }

  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = MediaQuery.disableAnimationsOf(context);
    if (next != _reducedMotion) {
      _reducedMotion = next;
    }
    _syncAnimations();
  }

  void _syncAnimations() {
    if (_reducedMotion) {
      if (_spinController.isAnimating) _spinController.stop();
      if (_waveController.isAnimating) _waveController.stop();
      return;
    }
    if (_isIndeterminate) {
      if (!_spinController.isAnimating) {
        _spinController.repeat();
      }
    } else if (_spinController.isAnimating) {
      _spinController.stop();
    }

    final needsWaveScroll = widget.wavy &&
        (_isIndeterminate ||
            KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(
                    _valueTo) >
                0.01);
    if (needsWaveScroll) {
      if (!_waveController.isAnimating) {
        _waveController.repeat();
      }
    } else if (_waveController.isAnimating) {
      _waveController.stop();
    }
  }

  double get _currentValue {
    final t = Curves.easeOutCubic.transform(_valueController.value);
    return _valueFrom + (_valueTo - _valueFrom) * t;
  }

  @override
  void dispose() {
    _spinController.dispose();
    _waveController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final activeColor = widget.color ?? colors.primary;
    final inactiveColor =
        widget.trackColor ?? activeColor.withValues(alpha: 0.18);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final showTrack = widget.showTrack ?? !_isIndeterminate;

    Widget content = LayoutBuilder(
      builder: (context, constraints) {
        final fallback =
            widget.size ?? KomaExpressiveProgressDefaults.circularSize;
        final double diameter;
        if (widget.size != null) {
          diameter = widget.size!;
        } else if (constraints.hasBoundedWidth && constraints.hasBoundedHeight) {
          diameter = math.min(constraints.maxWidth, constraints.maxHeight);
        } else if (constraints.hasBoundedWidth) {
          diameter = constraints.maxWidth;
        } else if (constraints.hasBoundedHeight) {
          diameter = constraints.maxHeight;
        } else {
          diameter = fallback;
        }
        final resolvedSize = diameter.clamp(10.0, 240.0);
        final resolvedStroke = widget.strokeWidth ??
            (resolvedSize <= 20
                ? 2.2
                : resolvedSize <= 30
                    ? 2.8
                    : KomaExpressiveProgressDefaults.circularStrokeWidth);
        final resolvedGap = widget.gapSize ??
            (resolvedSize <= 22
                ? 2.5
                : KomaExpressiveProgressDefaults.trackGapSize);

        return SizedBox.square(
          dimension: resolvedSize,
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: Listenable.merge([
                _spinController,
                _waveController,
                _valueController,
              ]),
              builder: (context, _) {
                return CustomPaint(
                  size: Size.square(resolvedSize),
                  painter: _M3ExpressiveCircularPainter(
                  value: _isIndeterminate ? null : _currentValue,
                  wavy: widget.wavy,
                  spin: reducedMotion ? 0.0 : _spinController.value,
                  wavePhase: reducedMotion ? 0.0 : _waveController.value,
                  strokeWidth: resolvedStroke,
                  gapSize: resolvedGap,
                  amplitudeOverride: widget.amplitude,
                  wavelengthOverride: widget.wavelength,
                  color: activeColor,
                  trackColor: inactiveColor,
                  showTrack: showTrack,
                ),
              );
            },
            ),
          ),
        );
      },
    );

    if (widget.semanticsLabel != null) {
      content = Semantics(
        label: widget.semanticsLabel,
        value: widget.value != null
            ? '${(widget.value!.clamp(0.0, 1.0) * 100).round()}%'
            : null,
        child: content,
      );
    }
    return content;
  }
}

class _M3ExpressiveCircularPainter extends CustomPainter {
  const _M3ExpressiveCircularPainter({
    required this.value,
    required this.wavy,
    required this.spin,
    required this.wavePhase,
    required this.strokeWidth,
    required this.gapSize,
    required this.amplitudeOverride,
    required this.wavelengthOverride,
    required this.color,
    required this.trackColor,
    required this.showTrack,
  });

  final double? value;
  final bool wavy;
  final double spin;
  final double wavePhase;
  final double strokeWidth;
  final double gapSize;
  final double? amplitudeOverride;
  final double? wavelengthOverride;
  final Color color;
  final Color trackColor;
  final bool showTrack;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxAmp = amplitudeOverride ?? (size.width * 0.05).clamp(0.75, 2.2);
    final ampFactor = !wavy
        ? 0.0
        : (value == null
            ? 1.0
            : KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(
                value!));
    final amplitude = maxAmp * ampFactor;
    final radius = math.max(
      2.0,
      (size.width / 2) - strokeWidth / 2 - maxAmp - 0.5,
    );

    final double startAngle;
    final double sweepAngle;
    if (value == null) {
      // M3 Expressive indeterminate breathing arc + continuous rotation.
      final breath = 0.5 - 0.5 * math.cos(spin * math.pi * 2.0);
      sweepAngle = (math.pi * 0.48) + (math.pi * 0.98) * breath;
      startAngle = -math.pi / 2 +
          spin * math.pi * 2.0 +
          math.sin(spin * math.pi * 2.0) * 0.42;
    } else {
      startAngle = -math.pi / 2;
      sweepAngle = (value!.clamp(0.0, 1.0)) * math.pi * 2.0;
    }

    // Angular gap = (gapSize + strokeWidth) / radius so rounded caps never kiss.
    final gapAngle = ((gapSize + strokeWidth) / math.max(radius, 4.0))
        .clamp(0.0, math.pi * 0.45);

    // 1. Inactive track arc (with M3 Expressive gap at both ends).
    if (showTrack) {
      final trackPaint = Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      final rect = Rect.fromCircle(center: center, radius: radius);

      if (sweepAngle <= 0.001) {
        canvas.drawCircle(center, radius, trackPaint);
      } else {
        final trackSweep = (math.pi * 2.0) - sweepAngle - (gapAngle * 2.0);
        if (trackSweep > 0.04) {
          canvas.drawArc(
            rect,
            startAngle + sweepAngle + gapAngle,
            trackSweep,
            false,
            trackPaint,
          );
        }
      }
    }

    if (sweepAngle <= 0.001) return;

    // 2. Active indicator arc (wavy or flat).
    final activePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    if (amplitude <= 0.05) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        activePaint,
      );
      return;
    }

    final circumference = 2.0 * math.pi * radius;
    final targetWavelength =
        wavelengthOverride ?? (size.width <= 24 ? 8.5 : 14.0);
    final waveCount = (circumference / targetWavelength).round().clamp(6, 14);
    final phase = wavePhase * math.pi * 2.0;

    final steps = math.max(32, (sweepAngle / (math.pi * 2.0) * 108).round());
    final path = Path();
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final theta = startAngle + sweepAngle * t;
      final endTaper = math.sin(t * math.pi).clamp(0.0, 1.0);
      final smoothTaper = math.pow(endTaper, 0.35).toDouble();
      final r = radius +
          amplitude * smoothTaper * math.sin(waveCount * theta - phase);
      final x = center.dx + r * math.cos(theta);
      final y = center.dy + r * math.sin(theta);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, activePaint);
  }

  @override
  bool shouldRepaint(_M3ExpressiveCircularPainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.wavy != wavy ||
        oldDelegate.spin != spin ||
        oldDelegate.wavePhase != wavePhase ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.gapSize != gapSize ||
        oldDelegate.amplitudeOverride != amplitudeOverride ||
        oldDelegate.wavelengthOverride != wavelengthOverride ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.showTrack != showTrack;
  }
}

/// Reusable Material 3 Expressive linear progress indicator supporting both
/// **wavy** (default) and **flat** styles, indeterminate and determinate modes,
/// M3 track gap separation, and the trailing circular stop indicator.
class KomaLinearProgressIndicator extends StatefulWidget {
  const KomaLinearProgressIndicator({
    super.key,
    this.value,
    this.wavy = true,
    this.minHeight = KomaExpressiveProgressDefaults.linearMinHeight,
    this.color,
    this.trackColor,
    this.gapSize = KomaExpressiveProgressDefaults.trackGapSize,
    this.stopIndicatorSize,
    this.showStopIndicator = true,
    this.amplitude,
    this.wavelength,
    this.semanticsLabel,
  });

  /// Progress in `[0.0, 1.0]`, or `null` for an indeterminate indicator.
  final double? value;

  /// Whether the active indicator renders as an M3 Expressive sinusoidal wave.
  final bool wavy;

  /// Thickness of the indicator and track strokes.
  final double minHeight;

  /// Active indicator & stop-indicator color. Defaults to `colors.primary`.
  final Color? color;

  /// Inactive track color. Defaults to `colors.surfaceHigh`.
  final Color? trackColor;

  /// Visual gap between the active indicator and the inactive track.
  final double gapSize;

  /// Diameter of the trailing circular stop indicator for determinate tracks.
  /// Defaults to `minHeight.clamp(2.5, 4.0)`.
  final double? stopIndicatorSize;

  /// Whether to paint the M3 Expressive trailing stop indicator on determinate
  /// tracks. Ignored for indeterminate indicators.
  final bool showStopIndicator;

  /// Peak wave amplitude in logical pixels when [wavy] is true.
  final double? amplitude;

  /// Distance between adjacent wave crests in logical pixels.
  final double? wavelength;

  final String? semanticsLabel;

  @override
  State<KomaLinearProgressIndicator> createState() =>
      _KomaLinearProgressIndicatorState();
}

class _KomaLinearProgressIndicatorState
    extends State<KomaLinearProgressIndicator>
    with TickerProviderStateMixin {
  late final AnimationController _indeterminateController;
  late final AnimationController _waveController;
  late final AnimationController _valueController;

  double _valueFrom = 0.0;
  double _valueTo = 0.0;

  bool get _isIndeterminate => widget.value == null;

  @override
  void initState() {
    super.initState();
    _indeterminateController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
    _valueTo = (widget.value ?? 0.0).clamp(0.0, 1.0);
    _valueFrom = _valueTo;
    _valueController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 1.0,
    );
    _syncAnimations();
  }

  @override
  void didUpdateWidget(KomaLinearProgressIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != null) {
      final next = widget.value!.clamp(0.0, 1.0);
      if ((next - _valueTo).abs() > 0.001) {
        _valueFrom = _currentValue;
        _valueTo = next;
        _valueController
          ..value = 0.0
          ..forward();
      }
    }
    _syncAnimations();
  }

  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = MediaQuery.disableAnimationsOf(context);
    if (next != _reducedMotion) {
      _reducedMotion = next;
    }
    _syncAnimations();
  }

  void _syncAnimations() {
    if (_reducedMotion) {
      if (_indeterminateController.isAnimating) {
        _indeterminateController.stop();
      }
      if (_waveController.isAnimating) _waveController.stop();
      return;
    }
    if (_isIndeterminate) {
      if (!_indeterminateController.isAnimating) {
        _indeterminateController.repeat();
      }
    } else if (_indeterminateController.isAnimating) {
      _indeterminateController.stop();
    }

    final needsWaveScroll = widget.wavy &&
        (_isIndeterminate ||
            KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(
                    _valueTo) >
                0.01);
    if (needsWaveScroll) {
      if (!_waveController.isAnimating) {
        _waveController.repeat();
      }
    } else if (_waveController.isAnimating) {
      _waveController.stop();
    }
  }

  double get _currentValue {
    final t = Curves.easeOutCubic.transform(_valueController.value);
    return _valueFrom + (_valueTo - _valueFrom) * t;
  }

  @override
  void dispose() {
    _indeterminateController.dispose();
    _waveController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final activeColor = widget.color ?? colors.primary;
    final inactiveColor = widget.trackColor ?? colors.surfaceHigh;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    final maxAmplitude = widget.wavy
        ? (widget.amplitude ??
            (widget.minHeight <= 3.5
                ? 2.0
                : KomaExpressiveProgressDefaults.linearWaveAmplitude))
        : 0.0;
    final totalHeight = widget.minHeight + (maxAmplitude * 2.0);
    final stopSize = widget.showStopIndicator && !_isIndeterminate
        ? (widget.stopIndicatorSize ?? widget.minHeight.clamp(2.5, 4.0))
        : 0.0;

    Widget content = SizedBox(
      height: totalHeight,
      width: double.infinity,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([
            _indeterminateController,
            _waveController,
            _valueController,
          ]),
          builder: (context, _) {
            return CustomPaint(
              size: Size(double.infinity, totalHeight),
              painter: _M3ExpressiveLinearPainter(
              value: _isIndeterminate ? null : _currentValue,
              wavy: widget.wavy,
              indeterminateT:
                  reducedMotion ? 0.35 : _indeterminateController.value,
              wavePhase: reducedMotion ? 0.0 : _waveController.value,
              strokeWidth: widget.minHeight,
              gapSize: widget.gapSize,
              stopSize: stopSize,
              maxAmplitude: maxAmplitude,
              wavelength: widget.wavelength ??
                  (_isIndeterminate
                      ? KomaExpressiveProgressDefaults
                          .linearIndeterminateWavelength
                      : KomaExpressiveProgressDefaults
                          .linearDeterminateWavelength),
              color: activeColor,
              trackColor: inactiveColor,
            ),
          );
        },
        ),
      ),
    );

    if (widget.semanticsLabel != null) {
      content = Semantics(
        label: widget.semanticsLabel,
        value: widget.value != null
            ? '${(widget.value!.clamp(0.0, 1.0) * 100).round()}%'
            : null,
        child: content,
      );
    }
    return content;
  }
}

class _M3ExpressiveLinearPainter extends CustomPainter {
  const _M3ExpressiveLinearPainter({
    required this.value,
    required this.wavy,
    required this.indeterminateT,
    required this.wavePhase,
    required this.strokeWidth,
    required this.gapSize,
    required this.stopSize,
    required this.maxAmplitude,
    required this.wavelength,
    required this.color,
    required this.trackColor,
  });

  final double? value;
  final bool wavy;
  final double indeterminateT;
  final double wavePhase;
  final double strokeWidth;
  final double gapSize;
  final double stopSize;
  final double maxAmplitude;
  final double wavelength;
  final Color color;
  final Color trackColor;

  static const Curve _line1Head = Cubic(0.2, 0.0, 0.8, 1.0);
  static const Curve _line1Tail = Cubic(0.4, 0.0, 1.0, 1.0);
  static const Curve _line2Head = Cubic(0.0, 0.0, 0.65, 1.0);
  static const Curve _line2Tail = Cubic(0.1, 0.0, 0.45, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final cy = size.height / 2;
    final capPad = strokeWidth / 2;
    final usableWidth = math.max(0.0, size.width - strokeWidth);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final activePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    if (value != null) {
      _paintDeterminate(
        canvas,
        size,
        cy,
        capPad,
        usableWidth,
        trackPaint,
        activePaint,
      );
    } else {
      _paintIndeterminate(
        canvas,
        size,
        cy,
        capPad,
        usableWidth,
        trackPaint,
        activePaint,
      );
    }
  }

  void _paintDeterminate(
    Canvas canvas,
    Size size,
    double cy,
    double capPad,
    double usableWidth,
    Paint trackPaint,
    Paint activePaint,
  ) {
    final p = value!.clamp(0.0, 1.0);
    final activeEndX = capPad + usableWidth * p;
    final trackEndX = size.width - capPad;

    // 1. Inactive track with M3 Expressive gap after the active indicator.
    final trackStartX = p <= 0.001
        ? capPad
        : activeEndX + gapSize + strokeWidth;
    if (trackStartX < trackEndX) {
      canvas.drawLine(
        Offset(trackStartX, cy),
        Offset(trackEndX, cy),
        trackPaint,
      );
    }

    // 2. Trailing circular stop indicator (M3 Expressive determinate end-stop).
    if (stopSize > 0.0 && p < 0.98) {
      final stopAlpha = ((0.98 - p) / 0.08).clamp(0.0, 1.0);
      final stopPaint = Paint()
        ..color = color.withValues(alpha: color.a * stopAlpha)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawCircle(
        Offset(size.width - (stopSize / 2) - 0.5, cy),
        stopSize / 2,
        stopPaint,
      );
    }

    // 3. Active indicator (wavy or flat).
    if (p <= 0.001) return;
    final amp = wavy
        ? maxAmplitude *
            KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(p)
        : 0.0;
    _drawSegment(
      canvas,
      capPad,
      activeEndX,
      cy,
      amp,
      activePaint,
    );
  }

  void _paintIndeterminate(
    Canvas canvas,
    Size size,
    double cy,
    double capPad,
    double usableWidth,
    Paint trackPaint,
    Paint activePaint,
  ) {
    final t = indeterminateT;

    // Two staggered segments matching Material 3 indeterminate linear curves.
    final seg1Head = _line1Head.transform((t / 0.75).clamp(0.0, 1.0));
    final seg1Tail = _line1Tail.transform(((t - 0.18) / 0.65).clamp(0.0, 1.0));
    final seg2Head = _line2Head.transform(((t - 0.52) / 0.48).clamp(0.0, 1.0));
    final seg2Tail = _line2Tail.transform(((t - 0.68) / 0.32).clamp(0.0, 1.0));

    final segments = <(double, double)>[];
    if (seg1Head - seg1Tail > 0.01) {
      segments.add((
        capPad + usableWidth * seg1Tail,
        capPad + usableWidth * seg1Head,
      ));
    }
    if (seg2Head - seg2Tail > 0.01) {
      segments.add((
        capPad + usableWidth * seg2Tail,
        capPad + usableWidth * seg2Head,
      ));
    }
    segments.sort((a, b) => a.$1.compareTo(b.$1));

    // Paint inactive track segments in the gaps around active segments.
    final padGap = gapSize + strokeWidth;
    double cursor = capPad;
    final trackEnd = size.width - capPad;
    for (final seg in segments) {
      final beforeEnd = seg.$1 - padGap;
      if (beforeEnd > cursor + 1.0) {
        canvas.drawLine(Offset(cursor, cy), Offset(beforeEnd, cy), trackPaint);
      }
      cursor = math.max(cursor, seg.$2 + padGap);
    }
    if (trackEnd > cursor + 1.0) {
      canvas.drawLine(Offset(cursor, cy), Offset(trackEnd, cy), trackPaint);
    }

    // Paint active segments (wavy or flat).
    final amp = wavy ? maxAmplitude : 0.0;
    for (final seg in segments) {
      _drawSegment(canvas, seg.$1, seg.$2, cy, amp, activePaint);
    }
  }

  void _drawSegment(
    Canvas canvas,
    double startX,
    double endX,
    double cy,
    double amplitude,
    Paint paint,
  ) {
    final length = endX - startX;
    if (length <= 0.5) {
      canvas.drawLine(Offset(startX, cy), Offset(endX, cy), paint);
      return;
    }
    if (amplitude <= 0.05 || length < 6.0) {
      canvas.drawLine(Offset(startX, cy), Offset(endX, cy), paint);
      return;
    }

    final phase = wavePhase * math.pi * 2.0;
    final steps = math.max(20, (length / 2.5).round());
    final path = Path();
    for (int i = 0; i <= steps; i++) {
      final frac = i / steps;
      final x = startX + length * frac;
      // Gently taper wave amplitude near the endpoints so rounded caps stay clean.
      final edgeTaper = math.sin(frac * math.pi).clamp(0.0, 1.0);
      final smoothTaper = math.pow(edgeTaper, 0.35).toDouble();
      final y = cy +
          amplitude *
              smoothTaper *
              math.sin((x / wavelength) * math.pi * 2.0 - phase);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_M3ExpressiveLinearPainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.wavy != wavy ||
        oldDelegate.indeterminateT != indeterminateT ||
        oldDelegate.wavePhase != wavePhase ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.gapSize != gapSize ||
        oldDelegate.stopSize != stopSize ||
        oldDelegate.maxAmplitude != maxAmplitude ||
        oldDelegate.wavelength != wavelength ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor;
  }
}
