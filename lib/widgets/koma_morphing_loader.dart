import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide MaterialShapes, RoundedPolygon;
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import 'koma_shape_morph.dart';

/// Indeterminate loader in the Material 3 Expressive idiom: a single filled
/// shape that morphs through 7 M3 Expressive polygons while rotating, instead
/// of a spinning arc.
///
/// The morph is a real polygon interpolation ([Morph] from
/// `material_new_shapes`), so the outline stays smooth at any size. One
/// controller drives one painter inside a [RepaintBoundary]; there is no
/// per-frame widget rebuild of the surrounding tree, and [TickerMode] mutes
/// the ticker when the host route is offstage.
class KomaMorphingLoader extends StatefulWidget {
  const KomaMorphingLoader({
    super.key,
    this.size = 36,
    this.color,
    this.period = const Duration(milliseconds: 4550),
    this.semanticsLabel = 'Loading',
    this.contained = false,
    this.containerColor,
  });

  /// Number of M3 Expressive shapes in the continuous morph cycle.
  static const int shapeCount = 7;

  static final List<RoundedPolygon> _shapes = [
    MaterialShapes.softBurst,
    MaterialShapes.cookie9Sided,
    MaterialShapes.pentagon,
    MaterialShapes.pill,
    MaterialShapes.sunny,
    MaterialShapes.cookie4Sided,
    MaterialShapes.oval,
  ];

  /// Edge length of the square box the loader occupies.
  final double size;

  /// Defaults to the active theme's primary accent.
  final Color? color;

  /// One full 7-shape morph-and-rotate cycle. Not a transition token: a loader
  /// needs an expressive ambient rhythm rather than the 50-1000ms interaction scale.
  final Duration period;

  final String? semanticsLabel;

  /// Whether to wrap the morphing shape inside a circular tinted pill container.
  final bool contained;

  /// Fill color of the container when [contained] is true.
  final Color? containerColor;

  @override
  State<KomaMorphingLoader> createState() => _KomaMorphingLoaderState();
}

class _KomaMorphingLoaderState extends State<KomaMorphingLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  late List<Morph> _morphs = _buildMorphs();

  List<Morph> _buildMorphs() {
    final shapeEdge = widget.contained ? widget.size * 0.62 : widget.size;
    final box = Size.square(shapeEdge);
    final fitted = [
      for (final shape in KomaMorphingLoader._shapes) fitKomaShape(shape, box),
    ];
    return [
      for (int i = 0; i < KomaMorphingLoader.shapeCount; i++)
        Morph(fitted[i], fitted[(i + 1) % KomaMorphingLoader.shapeCount]),
    ];
  }

  @override
  void didUpdateWidget(KomaMorphingLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.size != oldWidget.size ||
        widget.contained != oldWidget.contained) {
      _morphs = _buildMorphs();
    }
    if (widget.period != oldWidget.period) {
      _controller
        ..stop()
        ..duration = widget.period
        ..repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.komaColors.primary;
    final shapeEdge = widget.contained ? widget.size * 0.62 : widget.size;

    final morphGraphic = AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final phase = _controller.value;
        final total = phase * KomaMorphingLoader.shapeCount;
        final step = total.floor() % KomaMorphingLoader.shapeCount;
        final rawT = total - total.floor();
        final morphWindow = (rawT / 0.78).clamp(0.0, 1.0);
        final morphT = KomaEasing.emphasizedDecelerate.transform(morphWindow);
        final scale = 1.0 + 0.06 * math.sin(morphWindow * math.pi);
        // 7 * (pi/2) + (pi/2) + (pi/2) = 4*pi wrap at phase 1.0 -> 0.0.
        final rotation =
            step * (math.pi / 2) +
            morphT * (math.pi / 2) +
            phase * (math.pi / 2);
        return Transform.scale(
          scale: scale,
          child: SizedBox.square(
            dimension: shapeEdge,
            child: CustomPaint(
              painter: KomaShapeMorphPainter(
                morph: _morphs[step],
                progress: morphT,
                color: color,
                rotation: rotation,
              ),
            ),
          ),
        );
      },
    );

    final child = SizedBox(
      width: widget.size,
      height: widget.size,
      child: widget.contained
          ? DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.containerColor ?? color.withValues(alpha: 0.14),
              ),
              child: Center(child: morphGraphic),
            )
          : morphGraphic,
    );

    return Semantics(
      label: widget.semanticsLabel,
      child: RepaintBoundary(child: child),
    );
  }
}
