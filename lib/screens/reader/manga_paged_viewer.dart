import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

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

/// Ballistic [Simulation] replicating AndroidX `ViewPager`'s quintic ease-out
/// snap (`(t - 1)^5 + 1`) over a finite, velocity-scaled duration.
class ViewPagerQuinticSimulation extends Simulation {
  ViewPagerQuinticSimulation({
    required this.start,
    required this.end,
    required this.durationSeconds,
    super.tolerance,
  }) : assert(durationSeconds > 0);

  final double start;
  final double end;
  final double durationSeconds;

  double get _delta => end - start;

  @override
  double x(double time) {
    if (time <= 0.0) return start;
    if (time >= durationSeconds) return end;
    final s = (time / durationSeconds) - 1.0;
    return start + _delta * (s * s * s * s * s + 1.0);
  }

  @override
  double dx(double time) {
    if (time < 0.0 || time >= durationSeconds) return 0.0;
    final s = (time / durationSeconds) - 1.0;
    return (_delta / durationSeconds) * 5.0 * s * s * s * s;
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
  const FastPageScrollPhysics({super.parent});

  /// Minimum release velocity (logical px/s) to commit a page turn before
  /// crossing the 50% drag midpoint (modeled on Android `ViewPager`'s
  /// `MIN_FLING_VELOCITY`).
  static const double minFlingCommitVelocity = 280.0;

  /// Exact `ViewPager.distanceInfluenceForSnapDuration` sine shaping factor.
  static double distanceInfluenceForSnapDuration(double ratio) {
    final centered = (ratio - 0.5) * (0.3 * math.pi / 2.0);
    return math.sin(centered);
  }

  /// Computes Android `ViewPager.smoothScrollTo`'s velocity-scaled settle
  /// duration (in seconds) for a remaining snap distance of [distancePixels].
  static double computeSettleDurationSeconds({
    required double distancePixels,
    required double viewportDimension,
    required double velocity,
  }) {
    final dx = distancePixels.abs();
    if (dx <= 0.0 || viewportDimension <= 0.0) return 0.0;
    final halfWidth = viewportDimension * 0.5;
    final distanceRatio = (dx / viewportDimension).clamp(0.0, 1.0);
    final distance = halfWidth +
        halfWidth * distanceInfluenceForSnapDuration(distanceRatio);

    final speed = velocity.abs();
    final double durationMs;
    if (speed > 1.0) {
      durationMs = 4.0 * (1000.0 * (distance / speed));
    } else {
      final pageDelta = dx / viewportDimension;
      durationMs = (pageDelta + 1.0) * 180.0;
    }
    final minMs = math.max(90.0, 160.0 * distanceRatio.clamp(0.35, 1.0));
    return durationMs.clamp(minMs, 480.0) / 1000.0;
  }

  @override
  FastPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return FastPageScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 650.0,
        ratio: 1.0,
      );

  double _targetPixels(ScrollMetrics position, double velocity) {
    final pageWidth = position.viewportDimension;
    final page = position.pixels / pageWidth;
    double targetPage;
    if (velocity < -minFlingCommitVelocity) {
      targetPage = page.floorToDouble();
      if ((page - targetPage).abs() < 1e-3) targetPage -= 1.0;
    } else if (velocity > minFlingCommitVelocity) {
      targetPage = page.ceilToDouble();
      if ((targetPage - page).abs() < 1e-3) targetPage += 1.0;
    } else {
      targetPage = page.roundToDouble();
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
    final target = _targetPixels(position, velocity);
    final distance = target - position.pixels;
    if (distance.abs() <= tolerance.distance) {
      return null;
    }

    final durationSeconds = computeSettleDurationSeconds(
      distancePixels: distance,
      viewportDimension: pageWidth,
      velocity: velocity,
    );
    if (durationSeconds <= 0.0) return null;

    return ViewPagerQuinticSimulation(
      start: position.pixels,
      end: target,
      durationSeconds: durationSeconds,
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
class MangaPagedViewer extends StatelessWidget {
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

  Widget _buildPageView(bool locked) {
    return PageView.builder(
      controller: pageController,
      reverse: reverse,
      padEnds: false,
      onPageChanged: onPageChanged,
      itemCount: itemCount,
      allowImplicitScrolling: allowImplicitScrolling,
      physics: locked ? const NeverScrollableScrollPhysics() : scrollPhysics,
      itemBuilder: (context, index) => RepaintBoundary(
        child: itemBuilder(context, index),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = isZoomedListenable;
    return ColoredBox(
      color: backgroundColor,
      child: listenable == null
          ? _buildPageView(false)
          : ValueListenableBuilder<bool>(
              valueListenable: listenable,
              builder: (context, locked, _) => _buildPageView(locked),
            ),
    );
  }
}
