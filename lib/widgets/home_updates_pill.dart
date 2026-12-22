import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../theme/koma_typography.dart';
import 'koma_motion_widgets.dart';
import 'pressable.dart';

/// Floating glassmorphism pill anchored at the top-center of Home.
///
/// Appears only when [bellOutOfView] is true (the header notification bell has
/// scrolled off screen) and [unreadCount] > 0. Tapping opens the Updates screen
/// directly in one tap.
class HomeUpdatesPill extends StatefulWidget {
  const HomeUpdatesPill({
    super.key,
    required this.bellOutOfView,
    required this.unreadCount,
    required this.onTap,
  });

  final bool bellOutOfView;
  final int unreadCount;
  final VoidCallback onTap;

  bool get visible => bellOutOfView && unreadCount > 0;

  @override
  State<HomeUpdatesPill> createState() => _HomeUpdatesPillState();
}

class _HomeUpdatesPillState extends State<HomeUpdatesPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _nudgeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  late final Animation<double> _arrowOffsetY = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: -3.0)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 45,
    ),
    TweenSequenceItem(
      tween: Tween(begin: -3.0, end: 0.0)
          .chain(CurveTween(curve: Curves.easeInOutCubic)),
      weight: 55,
    ),
  ]).animate(_nudgeController);

  /// Preserves the last positive count while the pill slides out so it never
  /// flashes "0 New Updates" during the exit animation.
  int _displayCount = 0;

  @override
  void initState() {
    super.initState();
    if (widget.unreadCount > 0) {
      _displayCount = widget.unreadCount;
    }
  }

  @override
  void didUpdateWidget(HomeUpdatesPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.unreadCount > 0) {
      _displayCount = widget.unreadCount;
    }
    if (!oldWidget.visible && widget.visible) {
      final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (!reduceMotion) {
        _nudgeController.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _nudgeController.dispose();
    super.dispose();
  }

  String _labelFor(int count) {
    if (count == 1) return '1 New Update';
    final formatted = count > 99 ? '99+' : '$count';
    return '$formatted New Updates';
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.visible;
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = _labelFor(_displayCount > 0 ? _displayCount : 1);

    return KomaSpringPresence(
      visible: visible,
      maintainChildWhenHidden: false,
      slideOffset: const Offset(0, -1.2),
      initialScale: 0.92,
      enterSpring: KomaSprings.expressiveFastSpatial,
      exitSpring: KomaSprings.standardFastSpatial,
      child: PressableScale(
              key: const ValueKey('home_updates_pill'),
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onTap();
              },
              semanticLabel: '$label. Open updates.',
              child: RepaintBoundary(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.14),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                      BoxShadow(
                        color: colors.primary.withValues(alpha: isDark ? 0.14 : 0.08),
                        blurRadius: 20,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.fromLTRB(13, 0, 15, 0),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color.alphaBlend(
                                colors.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                                colors.surfaceHigh.withValues(alpha: isDark ? 0.78 : 0.88),
                              ),
                              colors.surface.withValues(alpha: isDark ? 0.80 : 0.90),
                            ],
                          ),
                          border: Border.all(
                            color: context.komaHairline(
                              isDark
                                  ? Colors.white.withValues(alpha: 0.16)
                                  : Colors.black.withValues(alpha: 0.09),
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedBuilder(
                              animation: _arrowOffsetY,
                              builder: (context, child) => Transform.translate(
                                offset: Offset(0, _arrowOffsetY.value),
                                child: child,
                              ),
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                size: 16,
                                color: colors.primary,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              label,
                              style: context.komaText.label.copyWith(
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
  }
}
