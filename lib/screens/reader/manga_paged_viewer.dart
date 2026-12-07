import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'manga_page_canvas.dart';

/// Fluid, critically-damped [PageScrollPhysics] tuned for Mihon-style
/// ViewPager page turns: glides smoothly (~165ms settle) with zero harsh
/// snap or rubbery bounce.
///
/// The spring is the single biggest lever on *when the next page starts
/// loading*. `PageScrollPhysics` only fires `ScrollEndNotification` once the
/// ballistic simulation drops under its distance/velocity tolerance, and the
/// reader starts prefetching from that notification. At `stiffness: 280,
/// ratio: 1.05` the settle tail ran ~450-500 ms, so a swipe that visually
/// finished in a third of a second kept the prefetch pipeline idle for the
/// rest of it. `stiffness: 650, ratio: 1.0` reaches the same tolerance in
/// ~165 ms and, being critically damped, still never overshoots the page.
class FastPageScrollPhysics extends PageScrollPhysics {
  const FastPageScrollPhysics({super.parent});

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
