import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../models/reader_scale_type.dart';

/// Pure viewport-normalized zoom and pan controller for a single paged manga
/// canvas.
///
/// Unlike `photo_view`, scale is always normalized to the fitted viewport
/// (`zoom == 1.0` means fitted to screen via the active `ReaderScaleType`), so
/// double-tap zoom and focal-point clamping work deterministically from Frame 0
/// without waiting for image dimensions to resolve.
class MangaPageController {
  static const double minZoom = 1.0;
  static const double maxZoom = 4.0;
  static const double minRubberBandZoom = 0.85;
  static const double maxRubberBandZoom = 4.8;
  static const double zoomThreshold = 1.01;

  double _zoom = minZoom;
  Offset _offset = Offset.zero;
  bool _pinchActive = false;
  bool _isSplitSpread = false;
  Size? _imageSize;
  ReaderScaleType _scaleType = ReaderScaleType.fitScreen;

  /// GPU transform matrix applied via `Transform(alignment: Alignment.topLeft)`.
  final ValueNotifier<Matrix4> matrixNotifier =
      ValueNotifier<Matrix4>(Matrix4.identity());

  /// True whenever the page is zoomed past `1.0×` or a multi-finger pinch /
  /// one-handed drag zoom is active. Used by `MangaPagedViewer` to lock
  /// `PageView` swiping cleanly.
  final ValueNotifier<bool> isZoomedNotifier = ValueNotifier<bool>(false);

  /// Active half index (`0` = reading start half, `1` = second half) when
  /// [ReaderSpreadMode.splitHalves] is active on a wide double-page spread.
  final ValueNotifier<int> spreadHalfNotifier = ValueNotifier<int>(0);

  double get zoom => _zoom;
  Offset get offset => _offset;
  bool get isZoomed => _zoom > zoomThreshold;
  bool get isInteractionLocked => _pinchActive || _zoom > zoomThreshold;
  bool get isSplitSpread => _isSplitSpread;
  int get spreadHalf => spreadHalfNotifier.value;
  Size? get imageSize => _imageSize;
  ReaderScaleType get scaleType => _scaleType;

  /// Marks whether this page is currently rendered as a split double-page spread.
  void setSplitSpread(bool split) {
    if (_isSplitSpread == split) return;
    _isSplitSpread = split;
    if (!split && spreadHalfNotifier.value != 0) {
      spreadHalfNotifier.value = 0;
    }
  }

  /// Steps between half 0 and half 1 of a split spread. Returns `true` when
  /// consumed internally, or `false` when already at the outer boundary.
  bool stepSpreadHalf(int delta) {
    if (!_isSplitSpread) return false;
    final target = spreadHalfNotifier.value + (delta > 0 ? 1 : -1);
    if (target < 0 || target > 1) return false;
    spreadHalfNotifier.value = target;
    reset();
    return true;
  }

  /// Auto-fits a wide double-page spread to viewport height and aligns it to
  /// the reading start edge (right edge in RTL, left edge in LTR) so the user
  /// can smoothly pan across both halves.
  void applySmartSpreadPan(Size viewportSize, {required bool isRtl}) {
    if (_imageSize == null ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return;
    }
    final fitted = fittedContentSize(
      imageSize: _imageSize,
      viewportSize: viewportSize,
      scaleType: _scaleType,
    );
    if (fitted.height <= 0) return;
    final targetZoom =
        (viewportSize.height / fitted.height).clamp(minZoom, 2.5);
    if (targetZoom <= zoomThreshold) return;
    final rawOffset = Offset(isRtl ? -1e6 : 1e6, 0);
    setTransform(
      zoom: targetZoom,
      offset: rawOffset,
      viewportSize: viewportSize,
    );
  }

  /// Records the decoded image's intrinsic pixel dimensions and active scale
  /// mode so zoomed pan clamping hugs the actual manga panel edges instead of
  /// allowing panning into black top/bottom/side letterbox borders.
  void setImageGeometry(Size? imageSize, ReaderScaleType scaleType) {
    _imageSize = imageSize;
    _scaleType = scaleType;
  }

  /// Computes the fitted size of the image inside [viewportSize] at `1.0×`.
  /// Falls back to [viewportSize] before the image's dimensions resolve.
  static Size fittedContentSize({
    required Size? imageSize,
    required Size viewportSize,
    ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  }) {
    if (imageSize == null ||
        imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return viewportSize;
    }
    final double scale = switch (scaleType) {
      ReaderScaleType.fitScreen => math.min(
          viewportSize.width / imageSize.width,
          viewportSize.height / imageSize.height,
        ),
      ReaderScaleType.fitWidth => viewportSize.width / imageSize.width,
      ReaderScaleType.fitHeight => viewportSize.height / imageSize.height,
      ReaderScaleType.originalSize => 1.0,
    };
    return Size(imageSize.width * scale, imageSize.height * scale);
  }

  /// Clamps [offset] so dead margins and black letterbox borders never enter
  /// [viewportSize] at [zoom] (Mihon-style image-edge clamping).
  static Offset clampOffset(
    Offset offset,
    double zoom,
    Size viewportSize, {
    Size? imageSize,
    ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  }) {
    if (zoom <= zoomThreshold ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return Offset.zero;
    }
    final content = fittedContentSize(
      imageSize: imageSize,
      viewportSize: viewportSize,
      scaleType: scaleType,
    );
    final w = viewportSize.width;
    final h = viewportSize.height;
    final scaledW = content.width * zoom;
    final scaledH = content.height * zoom;

    final double clampedX;
    if (scaledW <= w) {
      clampedX = (1.0 - zoom) * w / 2;
    } else {
      final marginX = (w - content.width) / 2;
      final minX = w - (w - marginX) * zoom;
      final maxX = -marginX * zoom;
      clampedX = offset.dx.clamp(minX, maxX);
    }

    final double clampedY;
    if (scaledH <= h) {
      clampedY = (1.0 - zoom) * h / 2;
    } else {
      final marginY = (h - content.height) / 2;
      final minY = h - (h - marginY) * zoom;
      final maxY = -marginY * zoom;
      clampedY = offset.dy.clamp(minY, maxY);
    }

    return Offset(clampedX, clampedY);
  }

  /// Computes the clamped pan offset that keeps [focal] (in viewport
  /// coordinates) pinned under the user's finger when scaling from
  /// `(fromZoom, fromOffset)` to [toZoom].
  static Offset computeFocalOffset({
    required Offset focal,
    required double fromZoom,
    required Offset fromOffset,
    required double toZoom,
    required Size viewportSize,
    Size? imageSize,
    ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  }) {
    if (toZoom <= zoomThreshold) return Offset.zero;
    final ratio = fromZoom > 0.01 ? toZoom / fromZoom : toZoom;
    final raw = Offset(
      focal.dx - (focal.dx - fromOffset.dx) * ratio,
      focal.dy - (focal.dy - fromOffset.dy) * ratio,
    );
    return clampOffset(
      raw,
      toZoom,
      viewportSize,
      imageSize: imageSize,
      scaleType: scaleType,
    );
  }

  /// Builds the 2D GPU `Matrix4` for `(zoom, offset)` within [viewportSize].
  static Matrix4 buildMatrix(
    double zoom,
    Offset offset,
    Size viewportSize, {
    Size? imageSize,
    ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  }) {
    if (zoom < minZoom &&
        viewportSize.width > 0 &&
        viewportSize.height > 0) {
      final dx = (viewportSize.width * (1.0 - zoom)) / 2;
      final dy = (viewportSize.height * (1.0 - zoom)) / 2;
      return Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(zoom, zoom, 1.0, 1.0);
    }
    final clamped = clampOffset(
      offset,
      zoom,
      viewportSize,
      imageSize: imageSize,
      scaleType: scaleType,
    );
    return Matrix4.identity()
      ..translateByDouble(clamped.dx, clamped.dy, 0.0, 1.0)
      ..scaleByDouble(zoom, zoom, 1.0, 1.0);
  }

  /// Updates zoom and pan offset atomically, clamping offset to the fitted
  /// image bounds within [viewportSize].
  void setTransform({
    required double zoom,
    required Offset offset,
    required Size viewportSize,
  }) {
    _zoom = zoom;
    _offset = zoom >= minZoom
        ? clampOffset(
            offset,
            zoom,
            viewportSize,
            imageSize: _imageSize,
            scaleType: _scaleType,
          )
        : Offset.zero;
    matrixNotifier.value = buildMatrix(
      _zoom,
      _offset,
      viewportSize,
      imageSize: _imageSize,
      scaleType: _scaleType,
    );
    _syncLock();
  }

  /// Sets an intermediate frame of a programmatic zoom animation directly
  /// without applying piecewise edge-clamping mid-flight. Both endpoints must
  /// already be valid clamped states so every frame follows a single smooth,
  /// monotonic curve with zero vertical/horizontal jitter across the
  /// `scaledH == viewportH` boundary or the `zoomThreshold` boundary.
  void setAnimatedTransform({
    required double zoom,
    required Offset offset,
    required Size viewportSize,
  }) {
    _zoom = zoom;
    _offset = offset;
    if (zoom < minZoom &&
        viewportSize.width > 0 &&
        viewportSize.height > 0) {
      final dx = (viewportSize.width * (1.0 - zoom)) / 2;
      final dy = (viewportSize.height * (1.0 - zoom)) / 2;
      matrixNotifier.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(zoom, zoom, 1.0, 1.0);
    } else {
      matrixNotifier.value = Matrix4.identity()
        ..translateByDouble(offset.dx, offset.dy, 0.0, 1.0)
        ..scaleByDouble(zoom, zoom, 1.0, 1.0);
    }
    _syncLock();
  }

  /// Marks whether a pinch or one-handed zoom drag is currently active so
  /// `PageView` stays locked even as zoom crosses `1.0×`.
  void setPinchActive(bool active) {
    if (_pinchActive == active) return;
    _pinchActive = active;
    _syncLock();
  }

  /// Resets immediately back to fitted `1.0×` and `Offset.zero`.
  void reset() {
    _zoom = minZoom;
    _offset = Offset.zero;
    _pinchActive = false;
    matrixNotifier.value = Matrix4.identity();
    _syncLock();
  }

  /// Called when device orientation or foldable screen dimensions change.
  /// Resets any active zoom so absolute matrix offsets computed for the
  /// previous viewport cannot leave the page mis-positioned or cropped.
  void onViewportResized(Size newSize) {
    if (!isInteractionLocked && _offset == Offset.zero && _zoom == minZoom) {
      return;
    }
    reset();
  }

  void _syncLock() {
    final locked = _pinchActive || _zoom > zoomThreshold;
    if (isZoomedNotifier.value != locked) {
      isZoomedNotifier.value = locked;
    }
  }

  void dispose() {
    matrixNotifier.dispose();
    isZoomedNotifier.dispose();
    spreadHalfNotifier.dispose();
  }
}
