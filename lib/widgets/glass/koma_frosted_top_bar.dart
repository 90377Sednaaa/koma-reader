import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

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
    final inner = includeStatusBar ? SafeArea(bottom: false, child: child) : child;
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
                    bottom: BorderSide(
                      color: context.komaHairline(
                        isDark
                            ? Colors.white.withValues(alpha: 0.10 * t)
                            : Colors.black.withValues(alpha: 0.08 * t),
                      ),
                    ),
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
