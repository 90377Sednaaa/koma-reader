import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../shell_metrics.dart';

/// Standard inner height of [AppTopBar], unified with [kKomaAppBarHeight].
const double kKomaAppTopBarHeight = kKomaAppBarHeight;

/// Scroll-reactive frosted glass wrapper for pinned top bars.
///
/// Mounts no [BackdropFilter] or extra compositing layer at rest
/// (`scrolled == false` once settled) so idle screens pay zero GPU blur cost.
class KomaFrostedTopBar extends StatelessWidget {
  const KomaFrostedTopBar({
    super.key,
    required this.scrolled,
    required this.child,
    this.includeStatusBar = true,
  });

  final bool scrolled;
  final Widget child;
  final bool includeStatusBar;

  @override
  Widget build(BuildContext context) {
    final inner =
        includeStatusBar ? SafeArea(bottom: false, child: child) : child;
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: scrolled ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: inner,
      builder: (context, t, child) {
        if (t <= 0.001) {
          return child!;
        }
        final borderColor = isDark
            ? Colors.white.withValues(alpha: 0.10 * t)
            : AppTheme.lightHairline.withValues(
                alpha: AppTheme.lightHairline.a * t,
              );
        return RepaintBoundary(
          child: ClipRect(
            child: BackdropFilter(
              key: const ValueKey('koma_frosted_top_bar_backdrop'),
              filter: ImageFilter.blur(sigmaX: 16 * t, sigmaY: 16 * t),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface.withValues(
                    alpha: (isDark ? 0.72 : 0.85) * t,
                  ),
                  border: Border(
                    bottom: BorderSide(color: borderColor),
                  ),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Pinned frosted-glass top bar layout for scrollable screens.
///
/// By default (`extendBodyBehindTopBar == false`), positions the body viewport
/// immediately below [topBar] (`top: statusBar + topBarHeight`) inside a
/// screen-bounded [ClipRect]. Scrollables built with `clipBehavior: Clip.none`
/// paint their scrolled-past content seamlessly underneath [KomaFrostedTopBar]'s
/// translucent blur while keeping `Scrollable.ensureVisible`, keyboard focus,
/// TalkBack reveal, scrollbars, and `RefreshIndicator` cleanly below the bar.
///
/// Set [extendBodyBehindTopBar] to `true` when the child clips to its own
/// bounds (such as a `TabBarView`), in which case `topInset` carries the full
/// header clearance (`statusBar + topBarHeight`).
class KomaFrostedPageLayout extends StatefulWidget {
  const KomaFrostedPageLayout({
    super.key,
    required this.topBar,
    required this.bodyBuilder,
    this.topBarHeight = kKomaAppTopBarHeight,
    this.scrollThreshold = 4.0,
    this.includeStatusBar = true,
    this.extendBodyBehindTopBar = false,
  });

  final Widget topBar;
  final Widget Function(BuildContext context, double topInset) bodyBuilder;
  final double topBarHeight;
  final double scrollThreshold;
  final bool includeStatusBar;
  final bool extendBodyBehindTopBar;

  @override
  State<KomaFrostedPageLayout> createState() => _KomaFrostedPageLayoutState();
}

class _KomaFrostedPageLayoutState extends State<KomaFrostedPageLayout> {
  final ValueNotifier<bool> _scrolled = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final next = notification.metrics.pixels > widget.scrollThreshold;
    if (next != _scrolled.value) {
      _scrolled.value = next;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final statusBar =
        widget.includeStatusBar ? MediaQuery.paddingOf(context).top : 0.0;
    final headerHeight = statusBar + widget.topBarHeight;
    final bodyTopInset = widget.extendBodyBehindTopBar ? headerHeight : 0.0;

    return ClipRect(
      child: Stack(
        children: [
          Positioned(
            top: widget.extendBodyBehindTopBar ? 0.0 : headerHeight,
            left: 0,
            right: 0,
            bottom: 0,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScrollNotification,
              child: MediaQuery.removePadding(
                context: context,
                removeTop: widget.includeStatusBar,
                child: widget.bodyBuilder(context, bodyTopInset),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ValueListenableBuilder<bool>(
              valueListenable: _scrolled,
              builder: (_, scrolled, child) => KomaFrostedTopBar(
                scrolled: scrolled,
                includeStatusBar: widget.includeStatusBar,
                child: child!,
              ),
              child: widget.topBar,
            ),
          ),
        ],
      ),
    );
  }
}
