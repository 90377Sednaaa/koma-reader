import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide MaterialShapes, RoundedPolygon;
import 'package:material_new_shapes/material_new_shapes.dart';

/// Material shape morphing for Koma.
///
/// The published Material shapes are normalized polygons, and [Morph] matches
/// their curves so a shape can be interpolated into another one frame by
/// frame. This file is the single place that knows how to fit a normalized
/// polygon into a widget box and paint one frame of a morph, so every caller
/// (the loading indicator today, future FAB and pill morphs) shares the same
/// geometry instead of re-deriving it.
///
/// Deliberately independent of `material_ui`: `material_new_shapes` only
/// depends on `flutter`, `meta` and `vector_math`, so the app keeps importing
/// `package:flutter/material.dart` everywhere.

/// Fits a normalized Material shape into [size], preserving its aspect ratio
/// and centering it.
RoundedPolygon fitKomaShape(RoundedPolygon polygon, Size size) {
  if (size.isEmpty) return polygon;
  final bounds = polygon.toPath().getBounds();
  if (bounds.width <= 0 || bounds.height <= 0) return polygon;

  final scale = math.min(
    size.width / bounds.width,
    size.height / bounds.height,
  );
  return polygon.transformed(
    (x, y) => (
      (x - bounds.center.dx) * scale + size.width / 2,
      (y - bounds.center.dy) * scale + size.height / 2,
    ),
  );
}

/// Paints one frame of a [Morph] as a filled shape.
class KomaShapeMorphPainter extends CustomPainter {
  KomaShapeMorphPainter({
    required this.morph,
    required this.progress,
    required this.color,
    this.rotation = 0,
    this.strokeWidth,
  });

  final Morph morph;
  final double progress;
  final Color color;

  /// Clockwise rotation in radians around the box center.
  final double rotation;

  /// When non-null the shape is stroked instead of filled.
  final double? strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final path = morph.toPath(
      progress: progress.clamp(0.0, 1.0),
      rotationPivotX: size.width / 2,
      rotationPivotY: size.height / 2,
    );

    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (strokeWidth != null) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth!
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    } else {
      paint.style = PaintingStyle.fill;
    }

    canvas.save();
    if (rotation != 0) {
      canvas.translate(size.width / 2, size.height / 2);
      canvas.rotate(rotation);
      canvas.translate(-size.width / 2, -size.height / 2);
    }
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant KomaShapeMorphPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.rotation != rotation ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.morph != morph;
  }
}
