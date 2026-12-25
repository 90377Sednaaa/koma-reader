import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/reader_page_turn_feel.dart';
import 'manga_page_canvas.dart';

/// Exact quintic ease-out curve from AndroidX `ViewPager` / Mihon
/// `DirectionalViewPager`: `f(t) = (t - 1)^5 + 1`.
///
/// Unlike a spring simulation (which accelerates from rest and trails off
/// asymptotically, and can overshoot on fast flicks near a page edge), this
/// curve enters at full glide velocity right as the finger lifts and feathers
/// smoothly to a dead stop at `t = 1.0` with zero bounce or overshoot.
class MihonViewPagerCurve extends Curve {
  const MihonViewPagerCurve();

  @override
  double transformInternal(double t) {
    final s = t - 1.0;
    return s * s * s * s * s + 1.0;
  }
}

/// Ballistic [Simulation] driving paged reader snaps with an ease-out
/// polynomial curve (`1 - (1 - t)^n`) over a finite, velocity-scaled duration.
///
/// Uses `exponent = 5` (AndroidX `ViewPager` / Mihon `DirectionalViewPager`
/// quintic `(t - 1)^5 + 1`) for all [ReaderPageTurnFeel] presets,
/// differentiated by their settle duration window.
class ViewPagerQuinticSimulation extends Simulation {
  ViewPagerQuinticSimulation({
    required this.start,
    required this.end,
    required this.durationSeconds,
    this.exponent = 5,
    super.tolerance,
  })  : assert(durationSeconds > 0),
        assert(exponent >= 2);

  final double start;
  final double end;
  final double durationSeconds;
  final int exponent;

  double get _delta => end - start;

  static double _pow(double base, int exp) {
    var result = 1.0;
    for (var i = 0; i < exp; i++) {
      result *= base;
    }
    return result;
  }

  @override
  double x(double time) {
    if (time <= 0.0) return start;
    if (time >= durationSeconds) return end;
    final rem = 1.0 - (time / durationSeconds);
    return start + _delta * (1.0 - _pow(rem, exponent));
  }

  @override
  double dx(double time) {
    if (time < 0.0 || time >= durationSeconds) return 0.0;
    final rem = 1.0 - (time / durationSeconds);
    return (_delta / durationSeconds) * exponent * _pow(rem, exponent - 1);
  }

  @override
  bool isDone(double time) => time >= durationSeconds;
}

/// Mihon / Android `ViewPager`-matched [PageScrollPhysics] that replaces
/// Flutter's default spring snap with Android `ViewPager`'s quintic ease-out
/// (`(t - 1)^5 + 1`), velocity-scaled settle duration, and fling commit
/// threshold.
///
/// Swipes glide immediately on release, never overshoot into neighboring pages,
/// and terminate cleanly on the exact settle frame so `ScrollEndNotification`
/// (which starts prefetching) fires without an asymptotic spring tail.
class FastPageScrollPhysics extends PageScrollPhysics {
  const FastPageScrollPhysics({
    super.parent,
    this.feel = ReaderPageTurnFeel.smooth,
    this.dragStartPageProvider,
    this.dragStartPixelsProvider,
    this.dragPointerTravelProvider,
    this.dragGestureVelocityProvider,
  });

  /// Minimum release velocity (logical px/s) to commit a page turn before
  /// crossing the 60% drag threshold — exact match to AndroidX `ViewPager` /
  /// Mihon `DirectionalViewPager`'s `MIN_FLING_VELOCITY = 400 dips/s`
  /// (Flutter scroll velocities are already in logical px/s).
  static const double minFlingCommitVelocity = 400.0;

  /// Minimum finger travel (logical px) for a fling to commit a page turn —
  /// exact match to `DirectionalViewPager.MIN_DISTANCE_FOR_FLING = 25 dips`.
  static const double minFlingCommitDistance = 25.0;

  /// Maximum settle duration in milliseconds (`ViewPager.MAX_SETTLE_DURATION`).
  static const double maxSettleDurationMs = 600.0;

  /// Zero-velocity base settle multiplier in milliseconds for `snappy` mode
  /// (`(pageDelta + 1) * 100` in `DirectionalViewPager.smoothScrollTo`).
  static const double zeroVelocityBaseMs = 100.0;

  /// Minimum settle floor in milliseconds for [ReaderPageTurnFeel.smooth] so
  /// fast flicks and slow drag-releases always glide through Mihon's quintic
  /// feathering tail cleanly across 20+ frames on 60Hz displays.
  static const double smoothMinSettleDurationMs = 340.0;

  /// Minimum settle floor in milliseconds for [ReaderPageTurnFeel.balanced]
  /// (~14–15 frames on 60Hz displays), tighter than `smooth` (340 ms) without
  /// `snappy`'s 16 ms floor.
  static const double balancedMinSettleDurationMs = 240.0;

  /// Selected page-turn feel (`smooth` default, `balanced`, or `snappy`).
  final ReaderPageTurnFeel feel;

  /// Optional provider returning the page index (`mCurItem`) at which the
  /// active drag started, enabling Mihon's asymmetric 60% snap threshold.
  final int? Function()? dragStartPageProvider;

  /// Optional provider returning the scroll offset (logical px) at which the
  /// active drag started, enabling Mihon's 25 dp minimum fling-distance gate
  /// when raw pointer travel is unavailable.
  final double? Function()? dragStartPixelsProvider;

  /// Optional provider returning total raw horizontal finger travel (logical
  /// px from `PointerDown` to release). On fast flicks, Flutter's
  /// `HorizontalDragGestureRecognizer` consumes the first `PointerMove` that
  /// crosses `kTouchSlop` (18 dp) before updating `position.pixels`, so a fast
  /// 60 dp flick can finish with only 0–6 dp of post-slop scroll delta.
  /// Measuring from `PointerDown` matches AndroidX `ViewPager`'s
  /// `|mLastMotionX - mInitialMotionX| > 25 dp` check accurately.
  final double? Function()? dragPointerTravelProvider;

  /// Optional provider returning the finger's own speed in scroll-axis
  /// pixels/s, measured from raw pointer timestamps (`DateTime.now()` at
  /// down/last move) rather than from `PointerEvent.timeStamp`.
  ///
  /// `GestureBinding.resamplingEnabled` (enabled by the reader) rewrites event
  /// timestamps onto vsync boundaries. While the frame clock is loaded - the
  /// first second after a chapter mounts, when pages are still decoding -
  /// those rewritten stamps can make Flutter's [VelocityTracker] report a
  /// near-zero release velocity, so a genuine fast flick is rejected and the
  /// pager glides back to the page it started on. This wall-clock estimate is
  /// immune to that and is only consulted when the framework velocity falls
  /// below [minFlingCommitVelocity].
  final double? Function()? dragGestureVelocityProvider;

  /// Returns a copy wired to live drag-start tracking providers while
  /// preserving [parent] and [feel].
  FastPageScrollPhysics withDragStartProviders({
    int? Function()? dragStartPageProvider,
    double? Function()? dragStartPixelsProvider,
    double? Function()? dragPointerTravelProvider,
    double? Function()? dragGestureVelocityProvider,
  }) {
    return FastPageScrollPhysics(
      parent: parent,
      feel: feel,
      dragStartPageProvider:
          dragStartPageProvider ?? this.dragStartPageProvider,
      dragStartPixelsProvider:
          dragStartPixelsProvider ?? this.dragStartPixelsProvider,
      dragPointerTravelProvider:
          dragPointerTravelProvider ?? this.dragPointerTravelProvider,
      dragGestureVelocityProvider:
          dragGestureVelocityProvider ?? this.dragGestureVelocityProvider,
    );
  }

  /// Exact `ViewPager.distanceInfluenceForSnapDuration` sine shaping factor.
  static double distanceInfluenceForSnapDuration(double ratio) {
    final centered = (ratio - 0.5) * (0.3 * math.pi / 2.0);
    return math.sin(centered);
  }

  /// Computes velocity-scaled settle duration (in seconds) for a remaining snap
  /// distance of [distancePixels].
  ///
  /// - [ReaderPageTurnFeel.smooth]: glides smoothly across 340–600 ms without
  ///   a zero-velocity drop-off cliff or abrupt fast-flick snaps.
  /// - [ReaderPageTurnFeel.balanced]: crisp mid-speed glide across 240–600 ms
  ///   with a shorter Mihon deceleration tail.
  /// - [ReaderPageTurnFeel.snappy]: exact AndroidX `ViewPager.smoothScrollTo`
  ///   timing (`(pageDelta + 1) * 100 ms` at zero velocity, 16–600 ms clamp).
  static double computeSettleDurationSeconds({
    required double distancePixels,
    required double viewportDimension,
    required double velocity,
    ReaderPageTurnFeel feel = ReaderPageTurnFeel.snappy,
  }) {
    final dx = distancePixels.abs();
    if (dx <= 0.0 || viewportDimension <= 0.0) return 0.0;
    final halfWidth = viewportDimension * 0.5;
    final distanceRatio = (dx / viewportDimension).clamp(0.0, 1.0);
    final distance = halfWidth +
        halfWidth * distanceInfluenceForSnapDuration(distanceRatio);

    final speed = velocity.abs();
    final double durationMs;
    switch (feel) {
      case ReaderPageTurnFeel.smooth:
        if (speed > 1.0) {
          durationMs = 4.5 * (1000.0 * (distance / speed)).roundToDouble();
        } else {
          final pageDelta = dx / viewportDimension;
          durationMs = smoothMinSettleDurationMs + pageDelta * 140.0;
        }
        return durationMs.clamp(
              smoothMinSettleDurationMs,
              maxSettleDurationMs,
            ) /
            1000.0;
      case ReaderPageTurnFeel.balanced:
        if (speed > 1.0) {
          durationMs = 4.0 * (1000.0 * (distance / speed)).roundToDouble();
        } else {
          final pageDelta = dx / viewportDimension;
          durationMs = balancedMinSettleDurationMs + pageDelta * 120.0;
        }
        return durationMs.clamp(
              balancedMinSettleDurationMs,
              maxSettleDurationMs,
            ) /
            1000.0;
      case ReaderPageTurnFeel.snappy:
        if (speed > 1.0) {
          durationMs = 4.0 * (1000.0 * (distance / speed)).roundToDouble();
        } else {
          final pageDelta = dx / viewportDimension;
          durationMs = (pageDelta + 1.0) * zeroVelocityBaseMs;
        }
        return durationMs.clamp(16.0, maxSettleDurationMs) / 1000.0;
    }
  }

  @override
  FastPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return FastPageScrollPhysics(
      parent: buildParent(ancestor),
      feel: feel,
      dragStartPageProvider: dragStartPageProvider,
      dragStartPixelsProvider: dragStartPixelsProvider,
      dragPointerTravelProvider: dragPointerTravelProvider,
      dragGestureVelocityProvider: dragGestureVelocityProvider,
    );
  }

  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 650.0,
        ratio: 1.0,
      );

  double _resolveCommitVelocity(double velocity) {
    final gestureVelocity = dragGestureVelocityProvider?.call();
    return velocity.abs() >= minFlingCommitVelocity
        ? velocity
        : (gestureVelocity != null &&
                gestureVelocity.abs() > minFlingCommitVelocity
            ? gestureVelocity
            : velocity);
  }

  double _targetPixels(
    ScrollMetrics position,
    double velocity,
    double commitVelocity,
  ) {
    final pageWidth = position.viewportDimension;
    final exactPage = position.pixels / pageWidth;
    final currentPage = exactPage.floor();
    final pageOffset = exactPage - currentPage;
    final anchorPage = dragStartPageProvider?.call();
    final dragStartPixels = dragStartPixelsProvider?.call();
    final pointerTravel = dragPointerTravelProvider?.call();

    // `DirectionalViewPager` checks `|totalDelta| > 25dp` from ACTION_DOWN.
    // Prefer raw pointer travel (exact ACTION_DOWN -> ACTION_UP distance) so a
    // fast 1-2 frame flick whose initial move crossed `kTouchSlop` (18dp) in
    // one jump is never rejected for having < 7dp of post-slop scroll delta.
    final minScrollDelta = (minFlingCommitDistance - kTouchSlop).clamp(
      0.0,
      minFlingCommitDistance,
    );
    final hasFlingDistance = pointerTravel != null
        ? pointerTravel.abs() > minFlingCommitDistance
        : (dragStartPixels == null ||
            (position.pixels - dragStartPixels).abs() > minScrollDelta ||
            velocity.abs() >= minFlingCommitVelocity * 2.0);

    double targetPage;
    if (hasFlingDistance && commitVelocity < -minFlingCommitVelocity) {
      targetPage = exactPage.floorToDouble();
      if ((exactPage - targetPage).abs() < 1e-3) targetPage -= 1.0;
    } else if (hasFlingDistance && commitVelocity > minFlingCommitVelocity) {
      targetPage = exactPage.ceilToDouble();
      if ((targetPage - exactPage).abs() < 1e-3) targetPage += 1.0;
    } else if (anchorPage != null) {
      // Exact Mihon / DirectionalViewPager 60% snap threshold:
      // forward from anchor requires >= 0.60; backward requires < 0.40.
      final truncator = currentPage >= anchorPage ? 0.4 : 0.6;
      targetPage = (currentPage + (pageOffset + truncator).floor()).toDouble();
    } else {
      targetPage = exactPage.roundToDouble();
    }
    return (targetPage * pageWidth)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    // Preserve boundary clamping/overscroll notifications at chapter edges.
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final pageWidth = position.viewportDimension;
    if (pageWidth <= 0.0) {
      return super.createBallisticSimulation(position, velocity);
    }

    final tolerance = toleranceFor(position);
    final commitVelocity = _resolveCommitVelocity(velocity);
    final target = _targetPixels(position, velocity, commitVelocity);
    final distance = target - position.pixels;
    if (distance.abs() <= tolerance.distance) {
      return null;
    }

    final durationSeconds = computeSettleDurationSeconds(
      distancePixels: distance,
      viewportDimension: pageWidth,
      velocity: commitVelocity,
      feel: feel,
    );
    if (durationSeconds <= 0.0) return null;

    return ViewPagerQuinticSimulation(
      start: position.pixels,
      end: target,
      durationSeconds: durationSeconds,
      exponent: feel.curveExponent,
      tolerance: tolerance,
    );
  }
}

/// Custom Mihon-style paged manga viewer replacing `PhotoViewGallery`.
///
/// Wraps a standard [PageView.builder] with:
/// - [FastPageScrollPhysics] when at `1.0×` and [NeverScrollableScrollPhysics]
///   while zoomed or pinching (driven by [isZoomedListenable] with zero
///   full-screen rebuilds).
/// - `allowImplicitScrolling: true` (Mihon's `offscreenPageLimit = 1`) so the
///   adjacent page is always pre-built before the user swipes.
/// - [loadingBuilder] exposed so tests and page canvases share one progress
///   contract.
class MangaPagedViewer extends StatefulWidget {
  const MangaPagedViewer({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.pageController,
    this.onPageChanged,
    this.reverse = false,
    this.allowImplicitScrolling = true,
    this.backgroundColor = Colors.black,
    this.scrollPhysics = const FastPageScrollPhysics(
      parent: ClampingScrollPhysics(),
    ),
    this.isZoomedListenable,
    this.loadingBuilder,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final PageController? pageController;
  final ValueChanged<int>? onPageChanged;
  final bool reverse;
  final bool allowImplicitScrolling;
  final Color backgroundColor;
  final ScrollPhysics scrollPhysics;
  final ValueListenable<bool>? isZoomedListenable;
  final MangaPageLoadingBuilder? loadingBuilder;

  @override
  State<MangaPagedViewer> createState() => _MangaPagedViewerState();
}

class _MangaPagedViewerState extends State<MangaPagedViewer> {
  int? _dragStartPage;
  double? _dragStartPixels;
  int? _activePointer;
  double? _pointerDownX;
  double? _lastPointerTravelX;
  final Stopwatch _gestureWatch = Stopwatch();
  final List<({int micros, double x})> _gestureSamples = [];
  bool _gestureVelocityConsumed = false;
  late ScrollPhysics _effectivePhysics = _bindPhysics(widget.scrollPhysics);

  ScrollPhysics _bindPhysics(ScrollPhysics base) {
    if (base is FastPageScrollPhysics &&
        base.dragStartPageProvider == null &&
        base.dragStartPixelsProvider == null &&
        base.dragPointerTravelProvider == null &&
        base.dragGestureVelocityProvider == null) {
      return base.withDragStartProviders(
        dragStartPageProvider: () => _dragStartPage,
        dragStartPixelsProvider: () => _dragStartPixels,
        dragPointerTravelProvider: () => _lastPointerTravelX,
        dragGestureVelocityProvider: _gesturePixelVelocity,
      );
    }
    return base;
  }

  @override
  void didUpdateWidget(covariant MangaPagedViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // `reverse` flips the sign mapping in [_gesturePixelVelocity], so the
    // physics must be rebound when the reading direction changes too.
    if (oldWidget.scrollPhysics != widget.scrollPhysics ||
        oldWidget.reverse != widget.reverse) {
      _effectivePhysics = _bindPhysics(widget.scrollPhysics);
    }
  }

  /// Wall-clock speed of the active gesture's release window, in scroll-axis
  /// pixels/s.
  ///
  /// Deliberately ignores `PointerEvent.timeStamp`: with pointer resampling on,
  /// the binding rewrites those stamps to vsync boundaries, and under load the
  /// resulting samples can yield a near-zero release velocity. Measuring over
  /// a sliding ~120ms monotonic window also prevents resting a thumb on the
  /// page before a flick from dragging down the average speed.
  double? _gesturePixelVelocity() {
    // Hand the estimate out at most once per gesture: the reader drives the
    // pager from two places while a zoomed panel is pulled past its edge, and
    // a second ballistic pass must not turn an extra page.
    if (_gestureVelocityConsumed) return null;
    // The estimate exists to compensate for pointer resampling, which only runs
    // under the production binding (see `shouldEnableTouchResampling`). A test
    // binding advances a synthetic clock while `Stopwatch` keeps ticking,
    // so a wall-clock speed there is noise, not a gesture.
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) return null;
    if (_gestureSamples.length < 2) return null;
    final newest = _gestureSamples.last;
    final oldest = _gestureSamples.first;
    final micros = newest.micros - oldest.micros;
    final dx = newest.x - oldest.x;
    // Require at least 6ms and 4dp of horizontal travel so degenerate/duplicate
    // pointer frames never produce spurious infinite velocities, while still
    // rescuing brisk 1-2 frame flicks on 60Hz/120Hz displays.
    if (micros < 6000 || dx.abs() < 4.0) return null;
    final screenVelocity = dx / (micros / 1000000.0);
    _gestureVelocityConsumed = true;
    // Screen dx -> scroll-axis pixels: dragging left increases the offset in
    // LTR and decreases it in RTL.
    return widget.reverse ? screenVelocity : -screenVelocity;
  }

  void _recordGestureSample(double x) {
    final nowMicros = _gestureWatch.elapsedMicroseconds;
    _gestureSamples.add((micros: nowMicros, x: x));
    const windowMicros = 120000;
    while (_gestureSamples.length > 2 &&
        nowMicros - _gestureSamples.first.micros > windowMicros) {
      _gestureSamples.removeAt(0);
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    _pointerDownX = event.position.dx;
    _lastPointerTravelX = 0.0;
    _gestureSamples.clear();
    _gestureWatch
      ..reset()
      ..start();
    _recordGestureSample(event.position.dx);
    _gestureVelocityConsumed = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || _pointerDownX == null) return;
    _lastPointerTravelX = (event.position.dx - _pointerDownX!).abs();
    _recordGestureSample(event.position.dx);
  }

  void _onPointerUpOrCancel(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (_pointerDownX != null) {
      _lastPointerTravelX = (event.position.dx - _pointerDownX!).abs();
    }
    _recordGestureSample(event.position.dx);
    _gestureWatch.stop();
    _activePointer = null;
    _pointerDownX = null;
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      final width = notification.metrics.viewportDimension;
      _dragStartPixels = notification.metrics.pixels;
      _dragStartPage =
          width > 0.0 ? (notification.metrics.pixels / width).round() : null;
    } else if (notification is ScrollEndNotification) {
      if (_activePointer == null) {
        _dragStartPage = null;
        _dragStartPixels = null;
        _lastPointerTravelX = null;
        _gestureSamples.clear();
        _gestureWatch
          ..stop()
          ..reset();
      }
    }
    return false;
  }

  Widget _buildPageView(bool locked) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUpOrCancel,
      onPointerCancel: _onPointerUpOrCancel,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: PageView.builder(
          controller: widget.pageController,
          reverse: widget.reverse,
          padEnds: false,
          // CRITICAL: Flutter's PageView wraps `physics` inside its stock
          // `_kPagePhysics.applyTo(physics)` whenever `pageSnapping` is true,
          // which intercepts `createBallisticSimulation` with Flutter's default
          // spring and silently bypasses `FastPageScrollPhysics`! Keeping
          // `pageSnapping: false` hands full page-snapping control to
          // `_effectivePhysics` (`FastPageScrollPhysics`).
          pageSnapping: false,
          onPageChanged: widget.onPageChanged,
          itemCount: widget.itemCount,
          allowImplicitScrolling: widget.allowImplicitScrolling,
          physics: locked
              ? NeverScrollableScrollPhysics(parent: _effectivePhysics)
              : _effectivePhysics,
          itemBuilder: (context, index) => RepaintBoundary(
            child: widget.itemBuilder(context, index),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = widget.isZoomedListenable;
    return ColoredBox(
      color: widget.backgroundColor,
      child: listenable == null
          ? _buildPageView(false)
          : ValueListenableBuilder<bool>(
              valueListenable: listenable,
              builder: (context, locked, _) => _buildPageView(locked),
            ),
    );
  }
}
