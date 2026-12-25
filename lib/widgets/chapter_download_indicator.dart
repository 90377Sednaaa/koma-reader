import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../services/download_service.dart';
import '../theme/app_theme.dart';

/// Material 3 Expressive chapter download indicator.
///
/// Visual lifecycle:
/// - [DownloadTaskStatus.none]: circular outline with a centered downward arrow.
/// - [DownloadTaskStatus.queued] or [DownloadTaskStatus.active] before page
///   progress starts: rotating sinusoidal wiggly arc around the downward arrow.
/// - [DownloadTaskStatus.active] with determinate progress: smoothly flattens
///   the wiggly line into a clean circular progress ring around the downward
///   arrow.
/// - [DownloadTaskStatus.downloaded]: seamlessly morphs into a filled solid
///   circle with a crisp checkmark inside.
/// - [DownloadTaskStatus.failed]: error outline icon in the secondary color.
class ChapterDownloadIndicator extends StatefulWidget {
  const ChapterDownloadIndicator({
    super.key,
    required this.status,
    this.progress,
    this.size = 22.0,
  });

  final DownloadTaskStatus status;
  final DownloadProgress? progress;
  final double size;

  @override
  State<ChapterDownloadIndicator> createState() =>
      _ChapterDownloadIndicatorState();
}

class _ChapterDownloadIndicatorState extends State<ChapterDownloadIndicator>
    with TickerProviderStateMixin {
  late final AnimationController _spinController;
  late final AnimationController _wiggleController;
  late final AnimationController _completeController;
  late final AnimationController _progressController;

  double _progressFrom = 0.0;
  double _progressTo = 0.0;

  bool _reducedMotion = false;

  bool get _isSpinning =>
      widget.status == DownloadTaskStatus.queued ||
      widget.status == DownloadTaskStatus.active;

  bool get _hasDeterminateProgress =>
      widget.status == DownloadTaskStatus.active &&
      widget.progress != null &&
      widget.progress!.total > 0 &&
      widget.progress!.done > 0;

  bool get _shouldWiggle => _isSpinning && !_hasDeterminateProgress;

  void _syncSpin() {
    final needsSpin =
        !_reducedMotion && (_shouldWiggle || _wiggleController.value > 0.01);
    if (needsSpin) {
      if (!_spinController.isAnimating) {
        _spinController.repeat();
      }
    } else if (_spinController.isAnimating) {
      _spinController.stop();
    }
  }

  double get _targetProgress {
    final p = widget.progress;
    if (widget.status == DownloadTaskStatus.downloaded) return 1.0;
    if (widget.status != DownloadTaskStatus.active || p == null || p.total <= 0) {
      return 0.0;
    }
    return (p.done / p.total).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _wiggleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: _shouldWiggle ? 1.0 : 0.0,
    )..addStatusListener((_) => _syncSpin());
    _completeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
      value: widget.status == DownloadTaskStatus.downloaded ? 1.0 : 0.0,
    );
    _progressTo = _targetProgress;
    _progressFrom = _progressTo;
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 1.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _syncSpin();
  }

  @override
  void didUpdateWidget(ChapterDownloadIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Morph smoothly between wiggly expressive spinner (1.0) and smooth
    // non-wiggly circular progress spinner (0.0).
    final targetWiggle = _shouldWiggle ? 1.0 : 0.0;
    if ((_wiggleController.value - targetWiggle).abs() > 0.001) {
      _wiggleController.animateTo(
        targetWiggle,
        curve: Curves.easeOutCubic,
      );
    }
    _syncSpin();

    // Seamless transition into the filled checkmark circle when downloaded.
    final targetComplete =
        widget.status == DownloadTaskStatus.downloaded ? 1.0 : 0.0;
    if ((_completeController.value - targetComplete).abs() > 0.001) {
      _completeController.animateTo(
        targetComplete,
        curve: Curves.easeOutCubic,
      );
    }

    // Smoothly interpolate determinate progress changes.
    final nextProgress = _targetProgress;
    if ((nextProgress - _progressTo).abs() > 0.001) {
      _progressFrom = _currentProgress;
      _progressTo = nextProgress;
      _progressController
        ..value = 0.0
        ..forward();
    }
  }

  double get _currentProgress {
    final t = Curves.easeOutCubic.transform(_progressController.value);
    return _progressFrom + (_progressTo - _progressFrom) * t;
  }

  @override
  void dispose() {
    _spinController.dispose();
    _wiggleController.dispose();
    _completeController.dispose();
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    if (widget.status == DownloadTaskStatus.failed) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: Center(
          child: Icon(
            Icons.error_outline_rounded,
            size: widget.size - 2,
            color: AppColors.danger,
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([
        _spinController,
        _wiggleController,
        _completeController,
        _progressController,
      ]),
      builder: (context, _) {
        final completeT = _completeController.value;
        final wiggleT = _wiggleController.value;
        final progress = _currentProgress;

        // Subtle spring pop when settling into the completed checkmark disc.
        final popScale = completeT > 0.0 && completeT < 1.0
            ? 1.0 + math.sin(completeT * math.pi) * 0.08
            : 1.0;

        // Cross-morph the center icon: downward arrow fades/shrinks out while
        // the checkmark scales/fades in seamlessly.
        final arrowOpacity = (1.0 - completeT * 2.2).clamp(0.0, 1.0);
        final arrowScale = 1.0 - (completeT * 0.35).clamp(0.0, 0.35);
        final checkOpacity = ((completeT - 0.32) / 0.68).clamp(0.0, 1.0);
        final checkScale = 0.55 +
            0.45 * Curves.easeOutBack.transform(checkOpacity).clamp(0.0, 1.12);

        final activeColor = colors.primary;
        final idleColor = colors.textMuted.withValues(alpha: 0.78);
        final ringColor = _isSpinning || completeT > 0.01
            ? activeColor
            : idleColor;
        final arrowColor = _isSpinning ? activeColor : idleColor;

        return Transform.scale(
          scale: popScale,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: Size.square(widget.size),
                    painter: _ExpressiveDownloadPainter(
                      status: widget.status,
                      spin: _reducedMotion ? 0.0 : _spinController.value,
                      wiggleAmount: wiggleT,
                      completeAmount: completeT,
                      progress: progress,
                      isDeterminate: _hasDeterminateProgress,
                      ringColor: ringColor,
                      trackColor: colors.primary.withValues(alpha: 0.18),
                    ),
                  ),
                ),
                if (arrowOpacity > 0.01)
                  Opacity(
                    opacity: arrowOpacity,
                    child: Transform.scale(
                      scale: arrowScale,
                      child: Icon(
                        Icons.arrow_downward_rounded,
                        size: widget.size * 0.58,
                        color: arrowColor,
                      ),
                    ),
                  ),
                if (checkOpacity > 0.01)
                  Opacity(
                    opacity: checkOpacity,
                    child: Transform.scale(
                      scale: checkScale,
                      child: Icon(
                        Icons.check_rounded,
                        size: widget.size * 0.64,
                        color: colors.onPrimary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ExpressiveDownloadPainter extends CustomPainter {
  const _ExpressiveDownloadPainter({
    required this.status,
    required this.spin,
    required this.wiggleAmount,
    required this.completeAmount,
    required this.progress,
    required this.isDeterminate,
    required this.ringColor,
    required this.trackColor,
  });

  final DownloadTaskStatus status;
  final double spin;
  final double wiggleAmount;
  final double completeAmount;
  final double progress;
  final bool isDeterminate;
  final Color ringColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final strokeWidth = size.width * 0.095; // ~2.1px at 22dp
    final baseRadius = (size.width / 2) - strokeWidth - 0.6;

    // 1. Completed filled circle (morphs in smoothly as completeAmount -> 1).
    if (completeAmount > 0.001) {
      final fillPaint = Paint()
        ..color = ringColor.withValues(alpha: completeAmount.clamp(0.0, 1.0))
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawCircle(
        center,
        (size.width / 2) * (0.76 + 0.24 * completeAmount),
        fillPaint,
      );
      if (completeAmount >= 0.99) return;
    }

    // 2. Idle outline ring (not downloaded).
    if (status == DownloadTaskStatus.none && completeAmount < 0.99) {
      final outlinePaint = Paint()
        ..color = ringColor.withValues(alpha: (1.0 - completeAmount).clamp(0.0, 1.0))
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.082
        ..isAntiAlias = true;
      canvas.drawCircle(center, baseRadius, outlinePaint);
      return;
    }

    // 3. Downloading / queued state: subtle track + wavy->smooth spinner arc.
    final ringAlpha = (1.0 - completeAmount).clamp(0.0, 1.0);
    if (ringAlpha <= 0.001) return;

    // Subtle track fades in as the spinner becomes determinate / non-wiggly.
    final trackAlpha = (1.0 - wiggleAmount) * ringAlpha;
    if (trackAlpha > 0.01) {
      final trackPaint = Paint()
        ..color = trackColor.withValues(alpha: trackColor.a * trackAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..isAntiAlias = true;
      canvas.drawCircle(center, baseRadius, trackPaint);
    }

    final arcPaint = Paint()
      ..color = ringColor.withValues(alpha: ringAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    // Sweep angle blends from an expressive indeterminate arc (~265 deg) to
    // the actual determinate progress arc (with a minimum visible arc).
    final indeterminateSweep = math.pi * 1.48;
    final determinateSweep = math.pi * 2.0 * progress.clamp(0.10, 1.0);
    final sweepAngle = isDeterminate
        ? determinateSweep + (indeterminateSweep - determinateSweep) * wiggleAmount
        : indeterminateSweep;

    // Start angle rotates continuously while wiggly, and anchors cleanly at
    // 12 o'clock (-pi / 2) once flattened into the determinate spinner.
    final startAngle = -math.pi / 2 + (spin * math.pi * 2.0 * wiggleAmount);

    if (wiggleAmount < 0.01) {
      // Pure smooth non-wiggly circular progress spinner.
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: baseRadius),
        startAngle,
        sweepAngle,
        false,
        arcPaint,
      );
      return;
    }

    // Material 3 Expressive sinusoidal wavy arc.
    const int waveCount = 9;
    final double maxAmplitude = size.width * 0.055; // ~1.2px at 22dp
    final double amplitude = maxAmplitude * wiggleAmount;
    final double wavePhase = spin * math.pi * 2.0 * 2.0;

    final int steps = math.max(36, (sweepAngle / (math.pi * 2) * 96).round());
    final path = Path();
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final theta = startAngle + sweepAngle * t;
      // Gently taper amplitude at the two rounded endpoints so caps stay crisp.
      final endTaper = math.sin(t * math.pi).clamp(0.0, 1.0);
      final smoothTaper = math.pow(endTaper, 0.35).toDouble();
      final r = baseRadius +
          amplitude * smoothTaper * math.sin(waveCount * theta - wavePhase);
      final x = center.dx + r * math.cos(theta);
      final y = center.dy + r * math.sin(theta);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, arcPaint);
  }

  @override
  bool shouldRepaint(_ExpressiveDownloadPainter oldDelegate) {
    return oldDelegate.status != status ||
        oldDelegate.spin != spin ||
        oldDelegate.wiggleAmount != wiggleAmount ||
        oldDelegate.completeAmount != completeAmount ||
        oldDelegate.progress != progress ||
        oldDelegate.isDeterminate != isDeterminate ||
        oldDelegate.ringColor != ringColor ||
        oldDelegate.trackColor != trackColor;
  }
}
