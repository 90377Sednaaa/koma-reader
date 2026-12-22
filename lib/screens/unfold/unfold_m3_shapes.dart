import 'dart:collection';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide MaterialShapes, RoundedPolygon;
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../widgets/koma_shape_morph.dart';

/// Curated Material 3 Expressive shapes sourced directly from [MaterialShapes].
enum UnfoldM3Shape {
  cookie9Sided,
  clover4Leaf,
  arch,
  softBurst,
  flower,
  gem,
  sunny,
  slanted,
  cookie6Sided,
  clover8Leaf,
  puffyDiamond,
  pill,
}

extension UnfoldM3ShapeX on UnfoldM3Shape {
  /// Returns the normalized Material 3 Expressive [RoundedPolygon] for this shape.
  RoundedPolygon get polygon {
    switch (this) {
      case UnfoldM3Shape.cookie9Sided:
        return MaterialShapes.cookie9Sided;
      case UnfoldM3Shape.clover4Leaf:
        return MaterialShapes.clover4Leaf;
      case UnfoldM3Shape.arch:
        return MaterialShapes.arch;
      case UnfoldM3Shape.softBurst:
        return MaterialShapes.softBurst;
      case UnfoldM3Shape.flower:
        return MaterialShapes.flower;
      case UnfoldM3Shape.gem:
        return MaterialShapes.gem;
      case UnfoldM3Shape.sunny:
        return MaterialShapes.sunny;
      case UnfoldM3Shape.slanted:
        return MaterialShapes.slanted;
      case UnfoldM3Shape.cookie6Sided:
        return MaterialShapes.cookie6Sided;
      case UnfoldM3Shape.clover8Leaf:
        return MaterialShapes.clover8Leaf;
      case UnfoldM3Shape.puffyDiamond:
        return MaterialShapes.puffyDiamond;
      case UnfoldM3Shape.pill:
        return MaterialShapes.pill;
    }
  }
}

class _UnfoldM3GeometryCache {
  _UnfoldM3GeometryCache._();

  static const int _maxEntries = 128;

  static final LinkedHashMap<String, RoundedPolygon> _polygons =
      LinkedHashMap<String, RoundedPolygon>();
  static final LinkedHashMap<String, Path> _paths = LinkedHashMap<String, Path>();
  static final LinkedHashMap<String, Morph> _morphs =
      LinkedHashMap<String, Morph>();

  static String _sizeKey(Size size) =>
      '${(size.width * 4).round()}x${(size.height * 4).round()}';

  static V _touchOrInsert<V>(
    LinkedHashMap<String, V> map,
    String key,
    V Function() create,
  ) {
    final existing = map.remove(key);
    if (existing != null) {
      map[key] = existing;
      return existing;
    }
    if (map.length >= _maxEntries) {
      map.remove(map.keys.first);
    }
    final created = create();
    map[key] = created;
    return created;
  }

  static RoundedPolygon fittedPolygon(UnfoldM3Shape shape, Size size) {
    final key = '${shape.index}:${_sizeKey(size)}';
    return _touchOrInsert(_polygons, key, () => fitKomaShape(shape.polygon, size));
  }

  static Path staticPath(UnfoldM3Shape shape, Size size) {
    final key = '${shape.index}:${_sizeKey(size)}';
    return _touchOrInsert(_paths, key, () => fittedPolygon(shape, size).toPath());
  }

  static Morph morphFor(UnfoldM3Shape from, UnfoldM3Shape to, Size size) {
    final key = '${from.index}->${to.index}:${_sizeKey(size)}';
    return _touchOrInsert(
      _morphs,
      key,
      () => Morph(fittedPolygon(from, size), fittedPolygon(to, size)),
    );
  }
}

/// Builds a pixel-fitted Material 3 Expressive [Path] for [shape] (or an
/// interpolated [Morph] path from [fromShape] to [shape] at [morphProgress]).
Path unfoldBuildM3ShapePath({
  required UnfoldM3Shape shape,
  required Size size,
  UnfoldM3Shape? fromShape,
  double morphProgress = 1.0,
}) {
  if (size.isEmpty || size.width <= 0 || size.height <= 0) {
    return Path();
  }
  final t = morphProgress.clamp(0.0, 1.0);
  if (fromShape == null || fromShape == shape || t >= 0.999) {
    return _UnfoldM3GeometryCache.staticPath(shape, size);
  }
  if (t <= 0.001) {
    return _UnfoldM3GeometryCache.staticPath(fromShape, size);
  }
  final morph = _UnfoldM3GeometryCache.morphFor(fromShape, shape, size);
  return morph.toPath(
    progress: t,
    rotationPivotX: size.width / 2,
    rotationPivotY: size.height / 2,
  );
}

/// Clips any child widget into an [UnfoldM3Shape] or live morphing transition.
class UnfoldM3Clipper extends CustomClipper<Path> {
  const UnfoldM3Clipper({
    required this.shape,
    this.fromShape,
    this.morphProgress = 1.0,
  });

  final UnfoldM3Shape shape;
  final UnfoldM3Shape? fromShape;
  final double morphProgress;

  @override
  Path getClip(Size size) => unfoldBuildM3ShapePath(
        shape: shape,
        fromShape: fromShape,
        size: size,
        morphProgress: morphProgress,
      );

  @override
  bool shouldReclip(covariant UnfoldM3Clipper oldClipper) =>
      oldClipper.shape != shape ||
      oldClipper.fromShape != fromShape ||
      oldClipper.morphProgress != morphProgress;
}

/// Paints a crisp contour outline tracing an [UnfoldM3Shape] or live morph.
class UnfoldM3ContourPainter extends CustomPainter {
  const UnfoldM3ContourPainter({
    required this.shape,
    required this.strokeColor,
    required this.strokeWidth,
    this.fromShape,
    this.morphProgress = 1.0,
    this.fillColor,
  });

  final UnfoldM3Shape shape;
  final UnfoldM3Shape? fromShape;
  final double morphProgress;
  final Color strokeColor;
  final double strokeWidth;
  final Color? fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final path = unfoldBuildM3ShapePath(
      shape: shape,
      fromShape: fromShape,
      size: size,
      morphProgress: morphProgress,
    );
    if (path.getBounds().isEmpty) return;

    if (fillColor != null && fillColor!.a > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = fillColor!
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }
    if (strokeWidth > 0 && strokeColor.a > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = strokeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant UnfoldM3ContourPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.fromShape != fromShape ||
      oldDelegate.morphProgress != morphProgress ||
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.fillColor != fillColor;
}

/// Frames a cover or badge inside a sculpted M3 polygon and optional outline.
class UnfoldM3ShapeFrame extends StatelessWidget {
  const UnfoldM3ShapeFrame({
    super.key,
    required this.shape,
    required this.size,
    required this.child,
    this.fromShape,
    this.morphProgress = 1.0,
    this.borderColor = const Color(0xEBFFFFFF),
    this.borderWidth = 2.0,
    this.backgroundColor,
  });

  final UnfoldM3Shape shape;
  final UnfoldM3Shape? fromShape;
  final double morphProgress;
  final Size size;
  final Widget child;
  final Color borderColor;
  final double borderWidth;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    Widget content = SizedBox(
      width: size.width,
      height: size.height,
      child: child,
    );

    if (backgroundColor != null) {
      content = ColoredBox(color: backgroundColor!, child: content);
    }

    content = ClipPath(
      clipper: UnfoldM3Clipper(
        shape: shape,
        fromShape: fromShape,
        morphProgress: morphProgress,
      ),
      child: content,
    );

    if (borderWidth > 0 && borderColor.a > 0) {
      content = CustomPaint(
        foregroundPainter: UnfoldM3ContourPainter(
          shape: shape,
          fromShape: fromShape,
          morphProgress: morphProgress,
          strokeColor: borderColor,
          strokeWidth: borderWidth,
        ),
        child: content,
      );
    }

    return SizedBox(
      width: size.width,
      height: size.height,
      child: content,
    );
  }
}

/// Declarative descriptor for a procedural M3 background motif accent.
@immutable
class UnfoldM3BackdropMotifSpec {
  const UnfoldM3BackdropMotifSpec({
    required this.shape,
    required this.x,
    required this.y,
    required this.sizeFraction,
    this.rotationDegrees = 0.0,
    this.filled = false,
    this.alpha = 0.16,
  });

  final UnfoldM3Shape shape;
  final double x;
  final double y;
  final double sizeFraction;
  final double rotationDegrees;
  final bool filled;
  final double alpha;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnfoldM3BackdropMotifSpec &&
          other.shape == shape &&
          other.x == x &&
          other.y == y &&
          other.sizeFraction == sizeFraction &&
          other.rotationDegrees == rotationDegrees &&
          other.filled == filled &&
          other.alpha == alpha;

  @override
  int get hashCode =>
      Object.hash(shape, x, y, sizeFraction, rotationDegrees, filled, alpha);
}

class _UnfoldM3BackdropMotifsPainter extends CustomPainter {
  const _UnfoldM3BackdropMotifsPainter({
    required this.motifs,
    required this.color,
    required this.strokeWidth,
  });

  final List<UnfoldM3BackdropMotifSpec> motifs;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || motifs.isEmpty) return;
    final minSide = math.min(size.width, size.height);

    for (final motif in motifs) {
      final boxSide = minSide * motif.sizeFraction.clamp(0.05, 1.2);
      final box = Size.square(boxSide);
      final path = unfoldBuildM3ShapePath(shape: motif.shape, size: box);
      if (path.getBounds().isEmpty) continue;

      final cx = motif.x * size.width;
      final cy = motif.y * size.height;

      canvas.save();
      canvas.translate(cx, cy);
      if (motif.rotationDegrees != 0) {
        canvas.rotate(motif.rotationDegrees * math.pi / 180.0);
      }
      canvas.translate(-boxSide / 2, -boxSide / 2);

      final paint = Paint()
        ..color = color.withValues(alpha: motif.alpha.clamp(0.0, 1.0))
        ..isAntiAlias = true
        ..style = motif.filled ? PaintingStyle.fill : PaintingStyle.stroke;
      if (!motif.filled) {
        paint
          ..strokeWidth = strokeWidth
          ..strokeJoin = StrokeJoin.round;
      }
      canvas.drawPath(path, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _UnfoldM3BackdropMotifsPainter oldDelegate) {
    if (oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.motifs.length != motifs.length) {
      return true;
    }
    for (int i = 0; i < motifs.length; i++) {
      if (oldDelegate.motifs[i] != motifs[i]) return true;
    }
    return false;
  }
}

/// Renders procedural Material 3 Expressive geometric accents behind cards/posters.
class UnfoldM3BackdropMotifs extends StatelessWidget {
  const UnfoldM3BackdropMotifs({
    super.key,
    required this.motifs,
    required this.color,
    this.strokeWidth = 2.0,
  });

  final List<UnfoldM3BackdropMotifSpec> motifs;
  final Color color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _UnfoldM3BackdropMotifsPainter(
            motifs: motifs,
            color: color,
            strokeWidth: strokeWidth,
          ),
        ),
      ),
    );
  }
}
