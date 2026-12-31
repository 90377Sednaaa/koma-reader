import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

import '../../models/reader_scale_type.dart';
import '../../models/reader_spread_mode.dart';
import 'manga_page_controller.dart';
import '../../services/mihon/mihon_native_image_provider.dart';
import 'reader_border_crop.dart';
import 'reader_image_decode.dart';

typedef MangaPageLoadingBuilder = Widget Function(
  BuildContext context,
  ImageChunkEvent? event,
);

/// GPU-composited zoomable manga page canvas replacing `PhotoView`.
///
/// Renders [imageProvider] inside a full-viewport `Transform` driven by
/// [MangaPageController.matrixNotifier], supporting:
/// - Smooth 2-finger focal-point pinch zoom (`0.85×` rubber-band to `4.0×` max)
/// - 1-finger pan with decelerating inertial glide while zoomed in
/// - Mihon / Google Maps one-handed double-tap + hold + vertical drag zoom
/// - True [ReaderScaleType] fitting (`fitScreen`, `fitWidth`, `fitHeight`,
///   `originalSize`) with crisp `FilterQuality.medium` sampling
class MangaPageCanvas extends StatefulWidget {
  const MangaPageCanvas({
    super.key,
    required this.imageProvider,
    required this.controller,
    this.scaleType = ReaderScaleType.fitScreen,
    this.backgroundColor = Colors.black,
    this.paintBackground = true,
    this.cropBorders = false,
    this.spreadMode = ReaderSpreadMode.smartPan,
    this.forcedHalfIndex,
    this.isRtl = false,
    this.loadingBuilder,
    this.errorBuilder,
    this.colorFilter,
    this.disableGestures = false,
    this.onDoubleTapDragStarted,
    this.onEdgeDragStart,
    this.onEdgeDragUpdate,
    this.onEdgeDragEnd,
    this.onImageSettled,
    this.onSpreadDetected,
    this.waitForIdle,
  });

  final ImageProvider imageProvider;
  final MangaPageController controller;
  final ReaderScaleType scaleType;
  final Color backgroundColor;

  /// When `false`, skips painting a per-page full-screen [ColoredBox] behind
  /// the image because the enclosing [MangaPagedViewer] already paints
  /// [backgroundColor] once. Eliminates redundant full-screen GPU overdraw and
  /// prevents per-page black backdrops from bleeding at subpixel page seams.
  final bool paintBackground;
  final bool cropBorders;
  final ReaderSpreadMode spreadMode;

  /// When non-null, locks this canvas to half `0` (first reading half) or
  /// half `1` (second reading half) of a split double-page spread instead of
  /// stepping via [MangaPageController.spreadHalfNotifier].
  final int? forcedHalfIndex;
  final bool isRtl;
  final MangaPageLoadingBuilder? loadingBuilder;
  final ImageErrorWidgetBuilder? errorBuilder;

  /// Optional per-page color filter applied directly on the decoded image
  /// subtree so chrome and offscreen pager layers avoid a whole-body saveLayer.
  final ColorFilter? colorFilter;
  final bool disableGestures;

  /// Invoked when one-handed double-tap + hold-drag zoom begins, so the parent
  /// screen can stop any running programmatic zoom animation.
  final VoidCallback? onDoubleTapDragStarted;

  /// Live 1:1 edge-pan handoff callbacks when the user drags past a pinned
  /// left/right edge of a zoomed-in panel, letting the parent `PageView`
  /// follow the user's finger directly just like an unzoomed swipe.
  final VoidCallback? onEdgeDragStart;
  final void Function(double dx, Offset globalPosition)? onEdgeDragUpdate;
  final ValueChanged<double>? onEdgeDragEnd;

  /// Called once [imageProvider] finishes loading or reports an error so
  /// Chunk-1 prefetch priority can release background slots.
  final VoidCallback? onImageSettled;

  /// Called once when [spreadMode] is [ReaderSpreadMode.splitHalves] and the
  /// resolved image is detected as a double-page spread so the pager can
  /// insert an adjacent slot for the second half.
  final VoidCallback? onSpreadDetected;

  /// Optional future completing once the surrounding pager settles, used to
  /// defer GPU-to-CPU border-crop analysis so `toByteData()` never hitches an
  /// active swipe animation.
  final Future<void> Function()? waitForIdle;

  @override
  State<MangaPageCanvas> createState() => _MangaPageCanvasState();
}

class _MangaPageCanvasState extends State<MangaPageCanvas>
    with TickerProviderStateMixin {
  final Map<int, Offset> _pointers = {};
  double _pinchStartDistance = 0;
  double _pinchStartZoom = 1.0;
  Offset _pinchStartOffset = Offset.zero;

  Offset? _lastPanPos;
  VelocityTracker? _panVelocityTracker;

  // Mihon-style live 1:1 edge-pan handoff while zoomed in.
  static const double _edgeDragDeadzone = 10.0;
  double _edgeOverscrollX = 0.0;
  bool _edgeDragActive = false;

  // One-handed double-tap + hold + vertical drag zoom tracking.
  DateTime? _lastTapDownTime;
  Offset? _lastTapDownPos;
  DateTime? _lastQuickTapUpTime;
  Offset? _lastQuickTapUpPos;
  bool _doubleTapDragArmed = false;
  bool _doubleTapDragActive = false;
  Offset _doubleTapDragAnchor = Offset.zero;
  double _doubleTapDragStartZoom = 1.0;
  Offset _doubleTapDragStartOffset = Offset.zero;

  AnimationController? _flingAnim;
  AnimationController? _snapAnim;
  Size _viewportSize = Size.zero;

  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  Size? _resolvedImageSize;
  BorderCropInsets _borderCrop = BorderCropInsets.zero;
  bool _smartSpreadApplied = false;
  bool _spreadReported = false;
  double _devicePixelRatio = 1.0;

  // On-demand crisp high-res zoom upgrade (Mihon sharp-zoom equivalent):
  // stays null at 1.0x so 11+ pages remain warm in ImageCache, pre-decodes
  // off-widget once settled at >= 1.75x zoom so the swap never blinks, and
  // evicts immediately upon zooming out.
  ImageProvider? _highResProvider;
  ImageStream? _highResStream;
  ImageStreamListener? _highResStreamListener;
  Timer? _highResZoomTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.matrixNotifier.addListener(_onControllerMatrixChanged);
  }

  void _onControllerMatrixChanged() {
    final zoom = widget.controller.zoom;
    if (zoom <= 1.15) {
      _clearHighResZoomProvider(rebuild: true);
      return;
    }
    if (zoom < kReaderHighResZoomThreshold) {
      _highResZoomTimer?.cancel();
      _highResZoomTimer = null;
      return;
    }
    if (_highResProvider != null || _highResStream != null) return;
    // Wait until pinch/fling settles so deep-zoom decode never contends with
    // active gesture frames.
    if (_pointers.length >= 2 ||
        (_flingAnim?.isAnimating ?? false) ||
        (_snapAnim?.isAnimating ?? false)) {
      _highResZoomTimer?.cancel();
      _highResZoomTimer = null;
      return;
    }
    _highResZoomTimer?.cancel();
    _highResZoomTimer = Timer(const Duration(milliseconds: 180), () {
      _highResZoomTimer = null;
      if (!mounted) return;
      if (widget.controller.zoom < kReaderHighResZoomThreshold) return;
      if (_pointers.length >= 2 ||
          (_flingAnim?.isAnimating ?? false) ||
          (_snapAnim?.isAnimating ?? false)) {
        return;
      }
      final upgraded = buildReaderHighResZoomProvider(widget.imageProvider);
      if (upgraded != null && upgraded != _highResProvider) {
        _preloadHighResZoomProvider(upgraded);
      }
    });
  }

  void _preloadHighResZoomProvider(ImageProvider upgraded) {
    _detachHighResStream();
    final stream = upgraded.resolve(createLocalImageConfiguration(context));
    _highResStream = stream;
    _highResStreamListener = ImageStreamListener(
      (ImageInfo info, bool _) {
        info.dispose();
        if (!mounted || widget.controller.zoom < kReaderHighResZoomThreshold) {
          _detachHighResStream();
          unawaited(upgraded.evict().catchError((Object _) => false));
          return;
        }
        if (_highResProvider != upgraded) {
          setState(() => _highResProvider = upgraded);
        }
      },
      onError: (_, _) {
        _detachHighResStream();
      },
    );
    stream.addListener(_highResStreamListener!);
  }

  void _detachHighResStream() {
    if (_highResStream != null && _highResStreamListener != null) {
      _highResStream!.removeListener(_highResStreamListener!);
    }
    _highResStream = null;
    _highResStreamListener = null;
  }

  void _clearHighResZoomProvider({required bool rebuild}) {
    _highResZoomTimer?.cancel();
    _highResZoomTimer = null;
    _detachHighResStream();
    final previous = _highResProvider;
    if (previous == null) return;
    _highResProvider = null;
    unawaited(previous.evict().catchError((Object _) => false));
    if (rebuild && mounted) {
      setState(() {});
    }
  }

  bool get _isLocalFileProvider {
    final p = widget.imageProvider;
    if (p is FileImage) return true;
    if (p is ResizeImage && p.imageProvider is FileImage) return true;
    return false;
  }

  static String? _localFilePathFor(ImageProvider provider) {
    final unwrapped =
        provider is ResizeImage ? provider.imageProvider : provider;
    if (unwrapped is FileImage) return unwrapped.file.path;
    if (unwrapped is MihonNativeImageProvider) {
      return MihonNativeImageProvider.resolvedFilePathFor(unwrapped);
    }
    return null;
  }

  bool get _canPan =>
      widget.controller.isZoomed || widget.controller.canPan(_viewportSize);

  void _syncGeometryAndSpread() {
    final raw = _resolvedImageSize;
    if (raw == null) {
      widget.controller.setSplitSpread(false);
      widget.controller.setImageGeometry(
        null,
        widget.scaleType,
        devicePixelRatio: _devicePixelRatio,
        viewportSize: _viewportSize,
      );
      return;
    }
    final borders = widget.cropBorders ? _borderCrop : BorderCropInsets.zero;
    final baseRect = borders.toNormalizedRect();
    final baseSize = Size(raw.width * baseRect.width, raw.height * baseRect.height);
    final isSpread = isDoublePageSpread(baseSize);
    final split =
        isSpread && widget.spreadMode == ReaderSpreadMode.splitHalves;
    // When the pager owns separate slots per half (`forcedHalfIndex != null`),
    // do not arm controller-local `stepSpreadHalf` so taps/swipes advance slots.
    widget.controller.setSplitSpread(split && widget.forcedHalfIndex == null);
    widget.controller.setImageGeometry(
      split ? Size(baseSize.width * 0.5, baseSize.height) : baseSize,
      widget.scaleType,
      devicePixelRatio: _devicePixelRatio,
      viewportSize: _viewportSize,
    );
    if (split && !_spreadReported) {
      _spreadReported = true;
      widget.onSpreadDetected?.call();
    }
    if (isSpread &&
        widget.spreadMode == ReaderSpreadMode.smartPan &&
        !_smartSpreadApplied &&
        !widget.controller.isZoomed &&
        _viewportSize != Size.zero) {
      _smartSpreadApplied = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.controller.isZoomed) return;
        widget.controller.applySmartSpreadPan(
          _viewportSize,
          isRtl: widget.isRtl,
        );
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    _resolveImageSize();
  }

  @override
  void dispose() {
    widget.controller.matrixNotifier.removeListener(_onControllerMatrixChanged);
    _clearHighResZoomProvider(rebuild: false);
    _detachImageStream();
    _flingAnim?.dispose();
    _snapAnim?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MangaPageCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.matrixNotifier
          .removeListener(_onControllerMatrixChanged);
      widget.controller.matrixNotifier.addListener(_onControllerMatrixChanged);
    }
    if (oldWidget.imageProvider != widget.imageProvider) {
      _clearHighResZoomProvider(rebuild: false);
      _resolvedImageSize = null;
      _borderCrop = BorderCropInsets.zero;
      _smartSpreadApplied = false;
      _spreadReported = false;
      _resolveImageSize();
    } else if (oldWidget.scaleType != widget.scaleType ||
        oldWidget.controller != widget.controller ||
        oldWidget.cropBorders != widget.cropBorders ||
        oldWidget.spreadMode != widget.spreadMode ||
        oldWidget.forcedHalfIndex != widget.forcedHalfIndex ||
        oldWidget.isRtl != widget.isRtl) {
      if (oldWidget.spreadMode != widget.spreadMode ||
          oldWidget.isRtl != widget.isRtl) {
        _smartSpreadApplied = false;
        _spreadReported = false;
      }
      if (widget.cropBorders && !oldWidget.cropBorders) {
        _resolveImageSize(forceAnalyzeBorders: true);
      } else {
        _syncGeometryAndSpread();
      }
    }
    if (oldWidget.controller != widget.controller) {
      _flingAnim?.stop();
      _snapAnim?.stop();
      _pointers.clear();
      _doubleTapDragArmed = false;
      _doubleTapDragActive = false;
    }
  }

  void _resolveImageSize({bool forceAnalyzeBorders = false}) {
    final stream = widget.imageProvider.resolve(
      createLocalImageConfiguration(context),
    );
    if (!forceAnalyzeBorders && stream.key == _imageStream?.key) {
      _syncGeometryAndSpread();
      return;
    }
    _detachImageStream();
    _imageStream = stream;
    final providerAtResolve = widget.imageProvider;
    _imageStreamListener = ImageStreamListener(
      (ImageInfo info, bool _) {
        try {
          final size = Size(
            info.image.width.toDouble(),
            info.image.height.toDouble(),
          );
          final sizeChanged = _resolvedImageSize != size;
          _resolvedImageSize = size;
          var cachedBorderApplied = false;
          if (widget.cropBorders) {
            final cached = ReaderBorderCropCache.peek(providerAtResolve);
            if (cached != null) {
              if (_borderCrop != cached) {
                _borderCrop = cached;
                cachedBorderApplied = true;
              }
            } else {
              // Retain a clone while waiting for pager idle so the underlying
              // ui.Image stays valid if the stream disposes it mid-swipe.
              final retainedImage = info.image.clone();
              final idleWait =
                  widget.waitForIdle?.call() ?? Future<void>.value();
              idleWait.then<BorderCropInsets?>((_) {
                if (!mounted || widget.imageProvider != providerAtResolve) {
                  retainedImage.dispose();
                  return null;
                }
                return ReaderBorderCropCache.analyze(
                  retainedImage,
                  cacheKey: providerAtResolve,
                  filePath: _localFilePathFor(providerAtResolve),
                ).whenComplete(retainedImage.dispose);
              }).then((insets) {
                if (insets == null ||
                    !mounted ||
                    widget.imageProvider != providerAtResolve) {
                  return;
                }
                if (insets != _borderCrop) {
                  setState(() => _borderCrop = insets);
                }
                _syncGeometryAndSpread();
              });
            }
          }
          if (mounted) {
            _syncGeometryAndSpread();
            final needsSplitRebuild = sizeChanged &&
                widget.spreadMode == ReaderSpreadMode.splitHalves &&
                isDoublePageSpread(size);
            final needsScaleRebuild = sizeChanged &&
                widget.scaleType != ReaderScaleType.fitScreen;
            if (needsSplitRebuild || needsScaleRebuild || cachedBorderApplied) {
              setState(() {});
            }
            widget.onImageSettled?.call();
          }
        } finally {
          // Release this listener's cloned ui.Image handle so textures don't
          // stay pinned in GPU memory after eviction.
          info.dispose();
        }
      },
      onError: (_, _) {
        if (mounted) {
          widget.onImageSettled?.call();
        }
      },
    );
    stream.addListener(_imageStreamListener!);
  }

  void _detachImageStream() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  BoxFit _boxFitFor(ReaderScaleType type) => switch (type) {
        ReaderScaleType.fitScreen => BoxFit.contain,
        ReaderScaleType.fitWidth => BoxFit.fitWidth,
        ReaderScaleType.fitHeight => BoxFit.fitHeight,
        ReaderScaleType.originalSize => BoxFit.none,
      };

  void _onPointerDown(PointerDownEvent event) {
    if (widget.disableGestures) return;
    _flingAnim?.stop();
    _snapAnim?.stop();
    _pointers[event.pointer] = event.localPosition;

    if (_pointers.length == 2) {
      _doubleTapDragArmed = false;
      _doubleTapDragActive = false;
      _lastPanPos = null;
      _panVelocityTracker = null;
      widget.controller.setPinchActive(true);
      _startPinch();
      return;
    }

    if (_pointers.length == 1) {
      final now = DateTime.now();
      final lastUpTime = _lastQuickTapUpTime;
      final lastUpPos = _lastQuickTapUpPos;
      if (lastUpTime != null &&
          lastUpPos != null &&
          now.difference(lastUpTime) <= const Duration(milliseconds: 300) &&
          (event.localPosition - lastUpPos).distance <= 44.0) {
        _doubleTapDragArmed = true;
        _doubleTapDragActive = false;
        _doubleTapDragAnchor = event.localPosition;
        _doubleTapDragStartZoom = widget.controller.zoom;
        _doubleTapDragStartOffset = widget.controller.offset;
      } else {
        _doubleTapDragArmed = false;
        _doubleTapDragActive = false;
      }
      _lastTapDownTime = now;
      _lastTapDownPos = event.localPosition;

      if (_canPan) {
        _lastPanPos = event.localPosition;
        _panVelocityTracker = VelocityTracker.withKind(event.kind)
          ..addPosition(event.timeStamp, event.localPosition);
        _edgeOverscrollX = 0.0;
        _edgeDragActive = false;
      }
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (widget.disableGestures) return;
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;

    if (_pointers.length >= 2) {
      _updatePinch();
      return;
    }

    if (_pointers.length == 1 && _doubleTapDragArmed) {
      final dy = event.localPosition.dy - _doubleTapDragAnchor.dy;
      final totalDist = (event.localPosition - _doubleTapDragAnchor).distance;
      if (!_doubleTapDragActive && dy.abs() > 12.0 && dy.abs() >= totalDist * 0.5) {
        _doubleTapDragActive = true;
        _lastPanPos = null;
        widget.controller.setPinchActive(true);
        widget.onDoubleTapDragStarted?.call();
      }
      if (_doubleTapDragActive) {
        // Drag down zooms in, drag up zooms out (Mihon / Google Maps convention).
        final scaleFactor = (1.0 + dy / 200.0).clamp(0.35, 4.0);
        final minFloor = widget.controller.minZoomFor(_viewportSize) *
            MangaPageController.minRubberBandZoom;
        final nextZoom = (_doubleTapDragStartZoom * scaleFactor).clamp(
          minFloor,
          MangaPageController.maxZoom,
        );
        final nextOffset = MangaPageController.computeFocalOffset(
          focal: _doubleTapDragAnchor,
          fromZoom: _doubleTapDragStartZoom,
          fromOffset: _doubleTapDragStartOffset,
          toZoom: nextZoom,
          viewportSize: _viewportSize,
          imageSize: widget.controller.imageSize,
          scaleType: widget.scaleType,
          devicePixelRatio: _devicePixelRatio,
        );
        widget.controller.setTransform(
          zoom: nextZoom,
          offset: nextOffset,
          viewportSize: _viewportSize,
        );
        return;
      }
    }

    if (_pointers.length == 1 && _canPan) {
      final prev = _lastPanPos;
      _lastPanPos = event.localPosition;
      if (prev == null) return;
      final delta = event.localPosition - prev;

      if (_edgeDragActive) {
        (_panVelocityTracker ??= VelocityTracker.withKind(event.kind))
            .addPosition(event.timeStamp, event.localPosition);
        widget.onEdgeDragUpdate?.call(delta.dx, event.position);
        return;
      }

      final beforeX = widget.controller.offset.dx;
      widget.controller.setTransform(
        zoom: widget.controller.zoom,
        offset: widget.controller.offset + delta,
        viewportSize: _viewportSize,
      );
      final afterX = widget.controller.offset.dx;

      // Once pinned at the left or right edge and dragging horizontally past
      // a short 10px deadzone, hand off live 1:1 dragging to the PageView.
      if (widget.onEdgeDragStart != null &&
          delta.dx.abs() > 0.5 &&
          delta.dx.abs() > delta.dy.abs() * 1.15 &&
          (afterX - beforeX).abs() < delta.dx.abs() * 0.25) {
        if (_edgeOverscrollX != 0 &&
            _edgeOverscrollX.sign != delta.dx.sign) {
          _edgeOverscrollX = 0.0;
        }
        _edgeOverscrollX += delta.dx;
        if (_edgeOverscrollX.abs() >= _edgeDragDeadzone) {
          _edgeDragActive = true;
          _edgeOverscrollX = 0.0;
          (_panVelocityTracker ??= VelocityTracker.withKind(event.kind))
              .addPosition(event.timeStamp, event.localPosition);
          widget.onEdgeDragStart!.call();
          widget.onEdgeDragUpdate?.call(delta.dx, event.position);
          return;
        }
      } else if ((afterX - beforeX).abs() >= delta.dx.abs() * 0.5) {
        _edgeOverscrollX = 0.0;
      }

      (_panVelocityTracker ??= VelocityTracker.withKind(event.kind))
          .addPosition(event.timeStamp, event.localPosition);
    }
  }

  void _onPointerUp(PointerEvent event) {
    if (widget.disableGestures) return;
    final wasOneFinger = _pointers.length == 1;
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) {
      _pinchStartDistance = 0;
    }

    if (_pointers.isEmpty) {
      final wasDoubleTapDrag = _doubleTapDragActive;
      _doubleTapDragArmed = false;
      _doubleTapDragActive = false;
      widget.controller.setPinchActive(false);

      // Record quick tap candidate for one-handed double-tap-and-drag.
      if (wasOneFinger && !wasDoubleTapDrag && event is PointerUpEvent) {
        final downTime = _lastTapDownTime;
        final downPos = _lastTapDownPos;
        if (downTime != null &&
            downPos != null &&
            DateTime.now().difference(downTime) <=
                const Duration(milliseconds: 220) &&
            (event.localPosition - downPos).distance <= 18.0) {
          _lastQuickTapUpTime = DateTime.now();
          _lastQuickTapUpPos = event.localPosition;
        } else {
          _lastQuickTapUpTime = null;
          _lastQuickTapUpPos = null;
        }
      } else {
        _lastQuickTapUpTime = null;
        _lastQuickTapUpPos = null;
      }

      _lastPanPos = null;
      _edgeOverscrollX = 0.0;
      final wasEdgeDrag = _edgeDragActive;
      _edgeDragActive = false;
      final velocity =
          _panVelocityTracker?.getVelocity().pixelsPerSecond ?? Offset.zero;
      _panVelocityTracker = null;

      if (wasEdgeDrag) {
        widget.onEdgeDragEnd?.call(velocity.dx);
        return;
      }

      final z = widget.controller.zoom;
      final floor = widget.controller.minZoomFor(_viewportSize);
      if (z < floor) {
        _snapToBounds(floor);
      } else if (z > MangaPageController.maxZoom) {
        _snapToBounds(MangaPageController.maxZoom);
      } else if (!wasDoubleTapDrag &&
          _canPan &&
          velocity.distance > 120.0) {
        _startFling(velocity);
      } else {
        // Pinch or drag settled without a fling/snap: re-evaluate on-demand
        // high-res zoom upgrade now that fingers have lifted.
        _onControllerMatrixChanged();
      }
    }
  }

  void _startPinch() {
    final pts = _pointers.values.toList(growable: false);
    if (pts.length < 2) return;
    _pinchStartDistance = (pts[0] - pts[1]).distance;
    _pinchStartZoom = widget.controller.zoom;
    _pinchStartOffset = widget.controller.offset;
  }

  void _updatePinch() {
    if (_pinchStartDistance <= 0) {
      _startPinch();
      return;
    }
    final pts = _pointers.values.toList(growable: false);
    if (pts.length < 2) return;
    final distance = (pts[0] - pts[1]).distance;
    if (distance <= 0) return;

    final focal = Offset(
      (pts[0].dx + pts[1].dx) / 2,
      (pts[0].dy + pts[1].dy) / 2,
    );
    final minFloor = widget.controller.minZoomFor(_viewportSize) *
        MangaPageController.minRubberBandZoom;
    final nextZoom = (_pinchStartZoom * (distance / _pinchStartDistance)).clamp(
      minFloor,
      MangaPageController.maxRubberBandZoom,
    );
    final nextOffset = MangaPageController.computeFocalOffset(
      focal: focal,
      fromZoom: _pinchStartZoom,
      fromOffset: _pinchStartOffset,
      toZoom: nextZoom,
      viewportSize: _viewportSize,
      imageSize: widget.controller.imageSize,
      scaleType: widget.scaleType,
      devicePixelRatio: _devicePixelRatio,
    );
    widget.controller.setTransform(
      zoom: nextZoom,
      offset: nextOffset,
      viewportSize: _viewportSize,
    );
  }

  /// Physics-based inertial glide when flicking across a zoomed-in panel.
  ///
  /// Uses [FrictionSimulation] so the glide launches at exact 1:1 release
  /// velocity (up to 4500 px/s) and coasts smoothly with realistic deceleration
  /// (~0.30s of velocity distance) instead of dropping speed on liftoff.
  void _startFling(Offset velocity) {
    _flingAnim?.dispose();
    final rawSpeed = velocity.distance;
    if (rawSpeed < 120.0) return;
    final speed = rawSpeed.clamp(120.0, 4500.0);
    final direction = velocity / rawSpeed;
    final startOffset = widget.controller.offset;

    final sim = FrictionSimulation(0.035, 0.0, speed);
    final anim = AnimationController.unbounded(vsync: this);
    _flingAnim = anim;
    anim.addListener(() {
      if (!mounted) return;
      final prevOffset = widget.controller.offset;
      widget.controller.setTransform(
        zoom: widget.controller.zoom,
        offset: startOffset + direction * anim.value,
        viewportSize: _viewportSize,
      );
      if (anim.value > 1.0 && widget.controller.offset == prevOffset) {
        anim.stop();
        _onControllerMatrixChanged();
      }
    });
    anim.addStatusListener((status) {
      if ((status == AnimationStatus.completed ||
              status == AnimationStatus.dismissed) &&
          mounted) {
        _onControllerMatrixChanged();
      }
    });
    anim.animateWith(sim);
  }

  void _snapToBounds(double targetZoom) {
    _snapAnim?.dispose();
    final startZoom = widget.controller.zoom;
    final startOffset = widget.controller.offset;
    final targetOffset = MangaPageController.clampOffset(
      startOffset,
      targetZoom,
      _viewportSize,
      imageSize: widget.controller.imageSize,
      scaleType: widget.scaleType,
      devicePixelRatio: _devicePixelRatio,
    );
    final anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _snapAnim = anim;
    anim.addListener(() {
      if (!mounted) return;
      final t = Curves.easeOutCubic.transform(anim.value);
      widget.controller.setAnimatedTransform(
        zoom: ui.lerpDouble(startZoom, targetZoom, t)!,
        offset: Offset.lerp(startOffset, targetOffset, t)!,
        viewportSize: _viewportSize,
      );
    });
    anim.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        if ((targetZoom - MangaPageController.minZoom).abs() <= 0.01 &&
            !widget.controller.canPan(_viewportSize)) {
          widget.controller.reset();
        }
        _onControllerMatrixChanged();
      }
    });
    anim.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final layout = LayoutBuilder(
      builder: (context, constraints) {
        final nextSize = constraints.biggest;
        if (_viewportSize != Size.zero &&
            ((nextSize.width - _viewportSize.width).abs() > 1.0 ||
                (nextSize.height - _viewportSize.height).abs() > 1.0)) {
          _flingAnim?.stop();
          _snapAnim?.stop();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            widget.controller.onViewportResized(nextSize);
          });
        }
        _viewportSize = nextSize;
        widget.controller.setViewportSize(nextSize);
        if (_resolvedImageSize != null &&
            widget.spreadMode == ReaderSpreadMode.smartPan &&
            !_smartSpreadApplied &&
            !widget.controller.isZoomed) {
          _syncGeometryAndSpread();
        }
        Widget buildImage(BoxFit fit) {
          final isLocal = _isLocalFileProvider;
          final effectiveProvider = _highResProvider ?? widget.imageProvider;
          Widget img = Image(
            image: effectiveProvider,
            fit: fit,
            alignment: Alignment.center,
            // Medium is mipmapped bilinear: manga line art stays clean, but
            // the fragment shader is a single bilinear tap instead of the
            // bicubic kernel `high` asks for. On a 2-core Mali-G57 that
            // difference is the raster budget while two full-page textures
            // are moving at once.
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              // Paint decoded frames directly without an offscreen
              // AnimatedOpacity `saveLayer` or a redundant 200px preview
              // double-decode so 60Hz swipes stay within frame budget.
              if (wasSynchronouslyLoaded || frame != null) {
                return child;
              }
              // Local/downloaded files decode in milliseconds; never flash
              // the network loading indicator while disk decode completes.
              if (isLocal) return const SizedBox.shrink();
              return widget.loadingBuilder?.call(context, null) ??
                  const SizedBox.shrink();
            },
            loadingBuilder: (isLocal ||
                    _highResProvider != null ||
                    _resolvedImageSize != null)
                ? null
                : (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return widget.loadingBuilder
                            ?.call(context, loadingProgress) ??
                        child;
                  },
            errorBuilder: widget.errorBuilder,
          );
          final filter = widget.colorFilter;
          if (filter != null) {
            img = ColorFiltered(
              key: const ValueKey('reader_color_filter_layer'),
              colorFilter: filter,
              child: img,
            );
          }
          return img;
        }

        Widget buildContent(int halfIndex) {
          final rawSize = _resolvedImageSize;
          final borders = widget.cropBorders
              ? _borderCrop
              : BorderCropInsets.zero;
          final baseRect = borders.toNormalizedRect();
          final isSplit = rawSize != null &&
              widget.spreadMode == ReaderSpreadMode.splitHalves &&
              isDoublePageSpread(Size(
                rawSize.width * baseRect.width,
                rawSize.height * baseRect.height,
              ));
          final cropRect = computeNormalizedPageCropRect(
            borders: borders,
            splitSpread: isSplit,
            halfIndex: halfIndex,
            isRtl: widget.isRtl,
          );
          final needsCrop = rawSize != null &&
              (cropRect.left > 0.001 ||
                  cropRect.top > 0.001 ||
                  cropRect.right < 0.999 ||
                  cropRect.bottom < 0.999);

          if (!needsCrop) {
            if (rawSize != null &&
                widget.scaleType != ReaderScaleType.fitScreen) {
              // Render non-fitScreen modes at their true logical fitted size
              // inside an unclipped OverflowBox so 1:1 physical pixels
              // (`originalSize`) and overflowing axes (`fitWidth`/`fitHeight`)
              // can pan and pinch-out cleanly without pre-clipping.
              final fitted = MangaPageController.fittedContentSize(
                imageSize: rawSize,
                viewportSize: nextSize,
                scaleType: widget.scaleType,
                devicePixelRatio: _devicePixelRatio,
              );
              return SizedBox.expand(
                child: OverflowBox(
                  minWidth: fitted.width,
                  maxWidth: fitted.width,
                  minHeight: fitted.height,
                  maxHeight: fitted.height,
                  alignment: Alignment.center,
                  child: buildImage(BoxFit.fill),
                ),
              );
            }
            return SizedBox.expand(
              child: buildImage(_boxFitFor(widget.scaleType)),
            );
          }

          final cropW = rawSize.width * cropRect.width;
          final cropH = rawSize.height * cropRect.height;
          final dx = -rawSize.width * cropRect.left;
          final dy = -rawSize.height * cropRect.top;
          final croppedCanvas = ClipRect(
            child: SizedBox(
              width: cropW,
              height: cropH,
              child: OverflowBox(
                maxWidth: rawSize.width,
                maxHeight: rawSize.height,
                minWidth: rawSize.width,
                minHeight: rawSize.height,
                alignment: Alignment.topLeft,
                child: Transform.translate(
                  offset: Offset(dx, dy),
                  child: SizedBox(
                    width: rawSize.width,
                    height: rawSize.height,
                    child: buildImage(BoxFit.fill),
                  ),
                ),
              ),
            ),
          );
          if (widget.scaleType != ReaderScaleType.fitScreen) {
            final fitted = MangaPageController.fittedContentSize(
              imageSize: Size(cropW, cropH),
              viewportSize: nextSize,
              scaleType: widget.scaleType,
              devicePixelRatio: _devicePixelRatio,
            );
            return SizedBox.expand(
              child: OverflowBox(
                minWidth: fitted.width,
                maxWidth: fitted.width,
                minHeight: fitted.height,
                maxHeight: fitted.height,
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.fill,
                  child: croppedCanvas,
                ),
              ),
            );
          }
          return SizedBox.expand(
            child: FittedBox(
              fit: _boxFitFor(widget.scaleType),
              alignment: Alignment.center,
              clipBehavior: Clip.hardEdge,
              child: croppedCanvas,
            ),
          );
        }

        final pageContent = widget.forcedHalfIndex != null
            ? buildContent(widget.forcedHalfIndex!)
            : ValueListenableBuilder<int>(
                valueListenable: widget.controller.spreadHalfNotifier,
                builder: (context, halfIndex, _) => buildContent(halfIndex),
              );

        final isScrollingListenable =
            Scrollable.maybeOf(context)?.position.isScrollingNotifier;

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerUp,
          child: ValueListenableBuilder<Matrix4>(
            valueListenable: widget.controller.matrixNotifier,
            builder: (context, matrix, child) {
              final isIdentity = matrix.isIdentity();
              final transformed = _PhysicalPixelSnapBox(
                devicePixelRatio: _devicePixelRatio,
                enabled: isIdentity,
                isScrollingListenable: isScrollingListenable,
                child: Transform(
                  transform: matrix,
                  alignment: Alignment.topLeft,
                  child: child,
                ),
              );
              // Keep ClipRect unconditionally in the tree and toggle its
              // clipBehavior (`Clip.none` is a zero-cost pass-through) so
              // starting or ending a double-tap zoom never changes widget-tree
              // shape or remounts the Image subtree (preventing zoom blink).
              return ClipRect(
                clipBehavior:
                    isIdentity && widget.scaleType == ReaderScaleType.fitScreen
                        ? Clip.none
                        : Clip.hardEdge,
                child: transformed,
              );
            },
            child: pageContent,
          ),
        );
      },
    );
    if (!widget.paintBackground) return layout;
    return ColoredBox(
      color: widget.backgroundColor,
      child: layout,
    );
  }
}

/// Snaps paint offsets to exact integer physical pixels only while a page is
/// unzoomed (`1.0×`) AND the enclosing pager is at rest (`!isScrolling`).
///
/// Leaving snapping disabled during active drags and ballistic settles avoids
/// 1-pixel stair-stepping judder during slow 90/120 Hz settle tails while
/// keeping idle pages crisp on exact physical pixel boundaries.
class _PhysicalPixelSnapBox extends SingleChildRenderObjectWidget {
  const _PhysicalPixelSnapBox({
    required this.devicePixelRatio,
    required this.enabled,
    this.isScrollingListenable,
    required super.child,
  });

  final double devicePixelRatio;
  final bool enabled;
  final ValueListenable<bool>? isScrollingListenable;

  @override
  _RenderPhysicalPixelSnapBox createRenderObject(BuildContext context) =>
      _RenderPhysicalPixelSnapBox(
        devicePixelRatio,
        enabled,
        isScrollingListenable,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPhysicalPixelSnapBox renderObject,
  ) {
    renderObject
      ..devicePixelRatio = devicePixelRatio
      ..enabled = enabled
      ..isScrollingListenable = isScrollingListenable;
  }
}

class _RenderPhysicalPixelSnapBox extends RenderProxyBox {
  _RenderPhysicalPixelSnapBox(
    this._devicePixelRatio,
    this._enabled,
    this._isScrollingListenable,
  );

  double _devicePixelRatio;
  bool _enabled;
  ValueListenable<bool>? _isScrollingListenable;

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsPaint();
  }

  set isScrollingListenable(ValueListenable<bool>? value) {
    if (_isScrollingListenable == value) return;
    if (attached) {
      _isScrollingListenable?.removeListener(_onScrollingChanged);
    }
    _isScrollingListenable = value;
    if (attached) {
      _isScrollingListenable?.addListener(_onScrollingChanged);
    }
    markNeedsPaint();
  }

  void _onScrollingChanged() => markNeedsPaint();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _isScrollingListenable?.addListener(_onScrollingChanged);
  }

  @override
  void detach() {
    _isScrollingListenable?.removeListener(_onScrollingChanged);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final isScrolling = _isScrollingListenable?.value ?? false;
    if (!_enabled || isScrolling || _devicePixelRatio <= 0) {
      super.paint(context, offset);
      return;
    }
    final dpr = _devicePixelRatio;
    final snappedX = (offset.dx * dpr).roundToDouble() / dpr;
    final snappedY = (offset.dy * dpr).roundToDouble() / dpr;
    super.paint(context, Offset(snappedX, snappedY));
  }
}
