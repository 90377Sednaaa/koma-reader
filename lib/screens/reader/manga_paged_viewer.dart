import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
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

/// Ballistic [Simulation] driving paged reader snaps with a strictly easing
/// power curve `1 - (1 - u)^p` over a finite, velocity-scaled duration.
///
/// Supports Mihon / AndroidX `ViewPager`'s exact quintic `(t - 1)^5 + 1`
/// (`exponent = 5`, used by [ReaderPageTurnFeel.smooth]), fluid quartic
/// `1 - (1 - t)^4` (`exponent = 4`, used by [ReaderPageTurnFeel.balanced]),
/// and crisp cubic `1 - (1 - t)^3` (`exponent = 3`, used by
/// [ReaderPageTurnFeel.snappy]).
class ViewPagerQuinticSimulation extends Simulation {
  ViewPagerQuinticSimulation({
    required this.start,
    required this.end,
    required this.durationSeconds,
    this.exponent = 5,
    this.initialVelocity,
    super.tolerance,
  })  : assert(durationSeconds > 0),
        assert(exponent >= 2);

  final double start;
  final double end;
  final double durationSeconds;
  final int exponent;

  /// Optional release velocity (logical px/s) to match continuously at `t = 0`.
  /// When null, uses the exact pure `1 - (1 - u)^exponent` ease-out curve
  /// (bit-for-bit AndroidX `ViewPager` / Mihon `DirectionalViewPager` when
  /// `exponent == 5`).
  final double? initialVelocity;

  double get _delta => end - start;

  static double _intPow(double base, int exp) {
    var result = 1.0;
    for (var i = 0; i < exp; i++) {
      result *= base;
    }
    return result;
  }

  /// Effective power exponent `p ∈ [max(2.2, 0.55 * n), n]` for the velocity-
  /// matched ease-out `f(u) = 1 - (1 - u)^p`.
  ///
  /// Because `p > 2.0` always:
  /// - Exact endpoints: `f(0) = 0`, `f(1) = 1`.
  /// - Exact 1:1 release velocity: `f'(0) = p` -> `dx(0) == v` inside `[minP, n]`.
  /// - Zero landing velocity AND zero landing jerk: `f'(1) = 0`, `f''(1) = 0`.
  /// - Strictly monotonically easing deceleration: `|f''(u)| = p(p-1)(1-u)^(p-2)`
  ///   is largest at release (`u = 0`) and tapers smoothly to `0` at landing —
  ///   NEVER accelerates post-liftoff, NEVER brakes harder mid-screen, and NEVER
  ///   slams into a stop at `u = 1`.
  double? get _matchedPower {
    final v = initialVelocity;
    if (v == null || exponent < 3 || _delta.abs() < 1e-6) return null;
    final raw = (v * durationSeconds) / _delta;
    final minPower = math.max(2.2, exponent * 0.55);
    final maxPower = exponent.toDouble();
    return raw.clamp(minPower, maxPower);
  }

  @override
  double x(double time) {
    if (time <= 0.0) return start;
    if (time >= durationSeconds) return end;
    final rem = 1.0 - (time / durationSeconds);
    final p = _matchedPower;
    if (p != null) {
      return start + _delta * (1.0 - math.pow(rem, p).toDouble());
    }
    return start + _delta * (1.0 - _intPow(rem, exponent));
  }

  @override
  double dx(double time) {
    if (time < 0.0 || time >= durationSeconds) return 0.0;
    final rem = 1.0 - (time / durationSeconds);
    final p = _matchedPower;
    if (p != null) {
      return (_delta / durationSeconds) *
          p *
          math.pow(rem, p - 1.0).toDouble();
    }
    return (_delta / durationSeconds) * exponent * _intPow(rem, exponent - 1);
  }

  @override
  bool isDone(double time) => time >= durationSeconds;
}

/// Velocity-continuous, critically-damped spring [Simulation] for paged finger
/// swipes.
///
/// Uses the finger's exact release velocity (`dx(0) == velocity`) at every
/// speed — from `0 px/s` dead-stop releases to rapid flicks — eliminating the
/// fixed-curve lift-off lurch while guaranteeing zero overshoot into adjacent
/// pages.
class PageSnapSpringSimulation extends Simulation {
  PageSnapSpringSimulation({
    required this.start,
    required this.end,
    required this.velocity,
    required double baseStiffness,
    required double dampingRatio,
    Tolerance tolerance = defaultTolerance,
  })  : assert(baseStiffness > 0),
        assert(dampingRatio >= 1.0),
        _effectiveSpring = _buildNonOvershootSpring(
          distance: end - start,
          velocity: velocity,
          baseStiffness: baseStiffness,
          dampingRatio: dampingRatio,
        ),
        super(tolerance: tolerance) {
    _inner = SpringSimulation(
      _effectiveSpring,
      start,
      end,
      velocity,
      tolerance: tolerance,
    );
  }

  /// Practical landing tolerance (`1.0 dp`, `15.0 dp/s`) so
  /// `ScrollEndNotification` fires crisply once the page is visually landed
  /// rather than stalling on an invisible sub-pixel asymptotic tail.
  static const Tolerance defaultTolerance = Tolerance(
    distance: 1.0,
    velocity: 15.0,
  );

  final double start;
  final double end;
  final double velocity;
  final SpringDescription _effectiveSpring;
  late final SpringSimulation _inner;

  SpringDescription get spring => _effectiveSpring;

  static SpringDescription _buildNonOvershootSpring({
    required double distance,
    required double velocity,
    required double baseStiffness,
    required double dampingRatio,
  }) {
    var stiffness = baseStiffness;
    final dx = distance.abs();
    // For a critically/overdamped spring (`dampingRatio >= 1.0`), `x(t)` never
    // crosses `end` when `omega_0 >= |v| / |dx|` along the target vector.
    if (dx > 1e-3 && velocity * distance > 0.0) {
      final omegaMin = velocity.abs() / dx;
      final minStiffness = omegaMin * omegaMin;
      if (minStiffness > stiffness) {
        stiffness = minStiffness;
      }
    }
    return SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: stiffness,
      ratio: dampingRatio,
    );
  }

  @override
  double x(double time) {
    if (time <= 0.0) return start;
    if (_inner.isDone(time)) return end;
    final value = _inner.x(time);
    if (end >= start && value > end) return end;
    if (end < start && value < end) return end;
    return value;
  }

  @override
  double dx(double time) {
    if (time < 0.0 || _inner.isDone(time)) return 0.0;
    return _inner.dx(time);
  }

  @override
  bool isDone(double time) => _inner.isDone(time);
}

/// Hybrid [PageScrollPhysics] for paged manga reading:
/// - **Finger swipes** launch a velocity-continuous, critically-damped
///   [PageSnapSpringSimulation] tuned per [ReaderPageTurnFeel] preset, with a
///   lightweight `180 dp/s` + 50% midpoint commit gate so casual one-handed
///   flicks feel effortless without ever overshooting.
/// - **Tap/volume turns** continue to use [ReaderPageTurnFeel.tapTurnCurve]
///   (quintic / quartic / cubic ease-out).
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
  /// crossing the 50% midpoint — low enough for effortless one-handed flicks
  /// while still letting deliberate slow drags cancel cleanly.
  static const double minFlingCommitVelocity = 180.0;

  /// Minimum finger travel (logical px) for a fling to commit a page turn —
  /// exact match to `DirectionalViewPager.MIN_DISTANCE_FOR_FLING = 25 dips`.
  static const double minFlingCommitDistance = 25.0;

  /// Maximum settle duration in milliseconds (`ViewPager.MAX_SETTLE_DURATION`).
  static const double maxSettleDurationMs = 600.0;

  /// Minimum fast-flick settle floor in milliseconds for
  /// [ReaderPageTurnFeel.smooth] (~7 frames @ 60Hz / ~14 frames @ 120Hz),
  /// preserving Mihon `DirectionalViewPager`'s full 5× dynamic range
  /// (`120–600 ms`) without collapsing ultra-fast flicks into 1-frame snaps.
  static const double smoothMinSettleDurationMs = 120.0;

  /// Minimum fast-flick settle floor in milliseconds for
  /// [ReaderPageTurnFeel.balanced] (`100–380 ms`).
  static const double balancedMinSettleDurationMs = 100.0;

  /// Minimum fast-flick settle floor in milliseconds for
  /// [ReaderPageTurnFeel.snappy] (`75–210 ms`) for crisp rapid-flip reading.
  static const double snappyMinSettleDurationMs = 75.0;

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
  /// pixels/s, measured from raw pointer timestamps (`Stopwatch` at down/move)
  /// rather than from `PointerEvent.timeStamp`.
  ///
  /// Acts as a rescue fallback if frame load during initial chapter mount or
  /// ultra-short 1–2 frame flicks causes Flutter's [VelocityTracker] to report
  /// a near-zero release velocity. Only consulted when the framework velocity
  /// falls below [minFlingCommitVelocity].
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
  /// Uses AndroidX `ViewPager` / Mihon `DirectionalViewPager`'s exact
  /// velocity-reciprocal formula `velScale * 1000 * distance / speed` for all
  /// real flicks (`|velocity| >= 400 dp/s`) and blends smoothly via a C¹
  /// smoothstep below `400 dp/s` into `ViewPager`'s proportional zero-velocity
  /// settle `(distanceRatio + 1) * zeroBaseMs` so there is never a cliff at
  /// `v = 0` while preserving Mihon's full dynamic velocity range:
  /// - [ReaderPageTurnFeel.smooth]: exact Mihon `4.0 * distance / v` (`120–600 ms`).
  /// - [ReaderPageTurnFeel.balanced]: fluid quartic `2.7 * distance / v` (`100–380 ms`).
  /// - [ReaderPageTurnFeel.snappy]: crisp rapid-flip `1.75 * distance / v` (`75–210 ms`).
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

    final (
      double minMs,
      double maxMs,
      double velScale,
      double zeroBaseMs,
    ) = switch (feel) {
      ReaderPageTurnFeel.smooth => (
          smoothMinSettleDurationMs,
          maxSettleDurationMs,
          4.0,
          135.0,
        ),
      ReaderPageTurnFeel.balanced => (
          balancedMinSettleDurationMs,
          380.0,
          2.7,
          105.0,
        ),
      ReaderPageTurnFeel.snappy => (
          snappyMinSettleDurationMs,
          210.0,
          1.75,
          75.0,
        ),
    };

    final zeroMs = ((distanceRatio + 1.0) * zeroBaseMs).clamp(minMs, maxMs);
    final speed = velocity.abs();
    if (speed <= 0.0) return zeroMs / 1000.0;

    final flingMs = (velScale * 1000.0 * distance / speed).clamp(minMs, maxMs);
    if (speed < minFlingCommitVelocity) {
      final t = speed / minFlingCommitVelocity;
      final blend = t * t * (3.0 - 2.0 * t);
      return (zeroMs + (flingMs - zeroMs) * blend) / 1000.0;
    }
    return flingMs / 1000.0;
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
        stiffness: feel.springStiffness,
        ratio: feel.springDampingRatio,
      );

  double _resolveCommitVelocity(ScrollMetrics position, double velocity) {
    // Always consume the one-shot gesture velocity token on the initial
    // ballistic launch even when Flutter's own `velocity` is already >= 400.
    // Otherwise `BallisticScrollActivity._end()` calls `goBallistic(0.0)` when
    // the first page turn lands on page N+1, reads the unconsumed token from
    // the previous swipe, and launches a second page turn to page N+2!
    final gestureVelocity = dragGestureVelocityProvider?.call();
    if (velocity.abs() >= minFlingCommitVelocity) return velocity;

    // Belt-and-suspenders guard against `BallisticScrollActivity._end()`
    // re-triggering on a zero-velocity settle pass after the pager has already
    // arrived squarely on a different integer page from `dragStartPage`.
    final pageWidth = position.viewportDimension;
    final anchorPage = dragStartPageProvider?.call();
    if (pageWidth > 0.0 && anchorPage != null) {
      final exactPage = position.pixels / pageWidth;
      final nearest = exactPage.round();
      if (nearest != anchorPage && (exactPage - nearest).abs() < 1e-2) {
        return velocity;
      }
    }

    if (gestureVelocity != null &&
        gestureVelocity.abs() > minFlingCommitVelocity) {
      return gestureVelocity;
    }
    return velocity;
  }

  double _targetPixels(
    ScrollMetrics position,
    double velocity,
    double commitVelocity,
  ) {
    final pageWidth = position.viewportDimension;
    final exactPage = position.pixels / pageWidth;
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
      if (anchorPage != null &&
          exactPage >= anchorPage &&
          (exactPage - anchorPage) < 0.25) {
        // Chained backward flick started while the previous turn was already
        // visually settled on `anchorPage`: advance to `anchorPage - 1` instead
        // of swallowing the swipe on `anchorPage`.
        targetPage = (anchorPage - 1).toDouble();
      } else {
        targetPage = exactPage.floorToDouble();
        if ((exactPage - targetPage).abs() < 1e-3) targetPage -= 1.0;
      }
    } else if (hasFlingDistance && commitVelocity > minFlingCommitVelocity) {
      if (anchorPage != null &&
          exactPage <= anchorPage &&
          (anchorPage - exactPage) < 0.25) {
        // Chained forward flick started while the previous turn was already
        // visually settled on `anchorPage`: advance to `anchorPage + 1` instead
        // of swallowing the swipe on `anchorPage`.
        targetPage = (anchorPage + 1).toDouble();
      } else {
        targetPage = exactPage.ceilToDouble();
        if ((targetPage - exactPage).abs() < 1e-3) targetPage += 1.0;
      }
    } else {
      // Standard 50% midpoint for slow/stationary releases so casual drags
      // never fight the reader.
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
    final commitVelocity = _resolveCommitVelocity(position, velocity);
    final target = _targetPixels(position, velocity, commitVelocity);
    final distance = target - position.pixels;
    if (distance.abs() <= tolerance.distance) {
      return null;
    }

    // Launch a critically-damped spring from the exact release velocity so
    // there is zero lift-off speed jump at any swipe speed and zero overshoot.
    final clampedVelocity = commitVelocity.clamp(-6000.0, 6000.0);
    return PageSnapSpringSimulation(
      start: position.pixels,
      end: target,
      velocity: clampedVelocity,
      baseStiffness: feel.springStiffness,
      dampingRatio: feel.springDampingRatio,
      tolerance: PageSnapSpringSimulation.defaultTolerance,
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
  /// Test-only override allowing [_MangaPagedViewerState._gesturePixelVelocity]
  /// to run under `TestWidgetsFlutterBinding` so widget tests can exercise the
  /// exact production gesture-velocity lifecycle (including
  /// `BallisticScrollActivity._end()` -> `goBallistic(0.0)`).
  @visibleForTesting
  static bool debugAllowGestureVelocityInTests = false;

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
  /// Cache 20% of a viewport beyond the visible page on each side when
  /// [MangaPagedViewer.allowImplicitScrolling] is enabled.
  ///
  /// At rest on page `N`, both `N - 1` and `N + 1` intersect the cache region
  /// and stay pre-built (exact Mihon `offscreenPageLimit = 1`). Unlike
  /// `PageView`'s default `1.0` viewport cache extent — which immediately
  /// mounts and starts decoding page `N + 2` on Frame 1 of every drag — `0.20`
  /// keeps `N - 1` alive through the drag-cancel zone (`0–20%`) and defers
  /// building `N + 2` until `80%` of the page turn is already complete,
  /// eliminating Frame-1 widget-build and image-decode hitches.
  static const ScrollCacheExtent _pagingCacheExtent =
      ScrollCacheExtent.viewport(0.20);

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
    // `BallisticScrollActivity._end()` always invokes `goBallistic(0.0)` upon
    // landing — a second ballistic pass must NEVER turn an extra page.
    if (_gestureVelocityConsumed) return null;
    _gestureVelocityConsumed = true;
    // Only run under the real production binding (a test binding advances a
    // synthetic clock while `Stopwatch` keeps ticking, so a wall-clock speed
    // there is noise unless explicitly opted in by a regression test).
    if (WidgetsBinding.instance is! WidgetsFlutterBinding &&
        !MangaPagedViewer.debugAllowGestureVelocityInTests) {
      return null;
    }
    if (_gestureSamples.length < 2) return null;
    final newest = _gestureSamples.last;
    final prev = _gestureSamples[_gestureSamples.length - 2];
    // If the user paused their thumb (> 45 ms with no movement before lifting),
    // treat it as a deliberate stationary release rather than rescuing a stale
    // drag speed.
    final tailGapMicros = newest.micros - prev.micros;
    final tailDx = newest.x - prev.x;
    if (tailGapMicros > 45000 && tailDx.abs() < 2.0) return null;

    final oldest = _gestureSamples.first;
    final micros = newest.micros - oldest.micros;
    final dx = newest.x - oldest.x;
    // Require at least 6ms and 4dp of horizontal travel so degenerate/duplicate
    // pointer frames never produce spurious infinite velocities, while still
    // rescuing brisk 1-2 frame flicks on 60Hz/120Hz displays.
    if (micros < 6000 || dx.abs() < 4.0) return null;
    // If the user reversed direction right before lifting to cancel a drag,
    // do not override Flutter's velocity with the older pre-reversal direction.
    if (tailDx.abs() >= 2.0 && tailDx.sign != dx.sign) return null;

    final screenVelocity = dx / (micros / 1000000.0);
    _gestureSamples.clear();
    // Screen dx -> scroll-axis pixels: dragging left increases the offset in
    // LTR and decreases it in RTL.
    return widget.reverse ? screenVelocity : -screenVelocity;
  }

  void _recordGestureSample(double x) {
    final nowMicros = _gestureWatch.elapsedMicroseconds;
    _gestureSamples.add((micros: nowMicros, x: x));
    // Short 65 ms release window reflects true release velocity rather than an
    // earlier fast drag followed by a pause.
    const windowMicros = 65000;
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
        child: PageView.custom(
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
          allowImplicitScrolling: widget.allowImplicitScrolling,
          scrollCacheExtent:
              widget.allowImplicitScrolling ? _pagingCacheExtent : null,
          physics: locked
              ? NeverScrollableScrollPhysics(parent: _effectivePhysics)
              : _effectivePhysics,
          // Avoid per-page offscreen RepaintBoundary layers: each page is a
          // decoded GPU image texture, so compositing directly into the
          // swapchain avoids redundant ~10 MB raster surfaces per visible page
          // AND eliminates the 1px fractional-pixel anti-aliased grey seam
          // between adjacent white manga pages during swipes.
          childrenDelegate: SliverChildBuilderDelegate(
            widget.itemBuilder,
            childCount: widget.itemCount,
            addRepaintBoundaries: false,
            addAutomaticKeepAlives: false,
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
