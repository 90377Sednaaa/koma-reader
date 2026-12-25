import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/koma_motion.dart';

/// Springy press feedback: scales down while touched, springs back on
/// release. Wraps any tappable or long-pressable card or cover.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
    this.haptics = true,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  /// Screen-reader label for the tappable. Supply this at call sites that
  /// render icon-only content; the primitive still exposes a button node
  /// when no label is given so TalkBack never sees a silent tap target.
  final String? semanticLabel;

  /// Whether the press itself ticks.
  ///
  /// Defaults on, so callers should not fire their own selection click from
  /// `onTap`: two method-channel roundtrips per tap feel like a buzz, not
  /// feedback. Turn it off for actions that already report a heavier result.
  final bool haptics;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale>
    with SingleTickerProviderStateMixin {
  /// 0 = resting scale, 1 = fully pressed. There is deliberately no fixed
  /// duration: both edges are spring simulations, so a release that lands
  /// mid-press continues from the press's velocity instead of restarting.
  ///
  /// The bounds sit outside 0..1 so the expressive release spring can
  /// overshoot instead of being clamped flat by the controller. A value
  /// below 0 renders as a scale above 1 (the rebound); a value above 1
  /// renders as a slightly deeper press.
  late final AnimationController _pressAnim = AnimationController(
    vsync: this,
    lowerBound: -0.2,
    upperBound: 1.2,
    value: 0,
  );

  void _press() {
    if (widget.haptics) HapticFeedback.selectionClick();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    // Stiff and near-critical going in: the finger should feel immediate.
    _pressAnim.springTo(1, spring: KomaSprings.standardFastSpatial);
  }

  void _release() {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      if (_pressAnim.value != 0) _pressAnim.value = 0;
      return;
    }
    // Bouncy coming out - the M3 Expressive signature on every tappable.
    _pressAnim.springTo(0, spring: KomaSprings.expressiveFastSpatial);
  }

  @override
  void dispose() {
    _pressAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: interactive,
      enabled: interactive,
      label: widget.semanticLabel,
      // Only claim an explicit node when we have a label; otherwise let
      // descendant semantics (card titles, etc.) pass through unchanged.
      container: widget.semanticLabel != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => _press(),
        onTapCancel: widget.onTap == null ? null : _release,
        onTapUp: widget.onTap == null ? null : (_) => _release(),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedBuilder(
          animation: _pressAnim,
          builder: (context, child) {
            final scale =
                1 - (1 - widget.pressedScale) * _pressAnim.value;
            return Transform.scale(scale: scale, child: child);
          },
          child: widget.child,
        ),
      ),
    );
  }
}
