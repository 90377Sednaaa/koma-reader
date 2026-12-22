import 'package:material_ui/material_ui.dart';

import '../theme/koma_motion.dart';

/// Material 3 Expressive spatial + effects presence container.
///
/// Decouples **spatial** motion (slide + scale, driven by an under-damped
/// M3 Expressive spring that can overshoot and is fully interruptible
/// mid-flight) from **effects** motion (opacity, driven by a critically-damped
/// effects spring that never overshoots or flickers).
class KomaSpringPresence extends StatefulWidget {
  const KomaSpringPresence({
    super.key,
    required this.visible,
    required this.child,
    this.slideOffset = const Offset(0, 0.25),
    this.initialScale = 0.94,
    this.enterSpring = KomaSprings.expressiveDefaultSpatial,
    this.exitSpring = KomaSprings.standardFastSpatial,
    this.effectsSpring = KomaSprings.expressiveDefaultEffects,
    this.animateOnMount = false,
    this.maintainChildWhenHidden = true,
  });

  final bool visible;
  final Widget child;

  /// Fractional offset (relative to child size) when hidden.
  final Offset slideOffset;

  /// Scale when hidden (interpolates to `1.0` when visible).
  final double initialScale;

  /// Spatial spring used when entering (`visible: false -> true`).
  final SpringDescription enterSpring;

  /// Spatial spring used when exiting (`visible: true -> false`).
  final SpringDescription exitSpring;

  /// Critically-damped spring used for opacity.
  final SpringDescription effectsSpring;

  /// If true and [visible] starts true, springs in from hidden on first mount.
  final bool animateOnMount;

  /// When false, unmounts [child] once the exit animation settles.
  final bool maintainChildWhenHidden;

  @override
  State<KomaSpringPresence> createState() => _KomaSpringPresenceState();
}

class _KomaSpringPresenceState extends State<KomaSpringPresence>
    with TickerProviderStateMixin {
  /// Spatial progress: `0.0` = hidden, `1.0` = resting visible.
  /// Bounds sit outside `0..1` so expressive springs can naturally overshoot.
  late final AnimationController _spatial = AnimationController(
    vsync: this,
    lowerBound: -0.25,
    upperBound: 1.25,
    value: widget.visible && !widget.animateOnMount ? 1.0 : 0.0,
  );

  /// Effects progress: strictly bounded `[0.0, 1.0]` for opacity.
  late final AnimationController _effects = AnimationController(
    vsync: this,
    lowerBound: 0.0,
    upperBound: 1.0,
    value: widget.visible && !widget.animateOnMount ? 1.0 : 0.0,
  );

  bool _isMountedVisible = true;

  @override
  void initState() {
    super.initState();
    _isMountedVisible = widget.visible || widget.maintainChildWhenHidden;
    if (widget.visible && widget.animateOnMount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.visible) {
          _drive(true);
        }
      });
    }
  }

  @override
  void didUpdateWidget(KomaSpringPresence oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible && !_isMountedVisible) {
        setState(() => _isMountedVisible = true);
      }
      _drive(widget.visible);
    }
  }

  void _drive(bool show) {
    final reduced = KomaMotion.reducedOf(context);
    final target = show ? 1.0 : 0.0;
    if (reduced) {
      _spatial.value = target;
      _effects.springTo(target, spring: widget.effectsSpring);
      if (!show && !widget.maintainChildWhenHidden) {
        setState(() => _isMountedVisible = false);
      }
      return;
    }

    _spatial.springTo(
      target,
      spring: show ? widget.enterSpring : widget.exitSpring,
    );
    final future = _effects.springTo(
      target,
      spring: widget.effectsSpring,
    );
    if (!show && !widget.maintainChildWhenHidden) {
      future.whenCompleteOrCancel(() {
        if (mounted && !widget.visible && _effects.value <= 0.01) {
          setState(() => _isMountedVisible = false);
        }
      });
    }
  }

  @override
  void dispose() {
    _spatial.dispose();
    _effects.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.maintainChildWhenHidden && !_isMountedVisible) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      ignoring: !widget.visible,
      child: AnimatedBuilder(
        animation: Listenable.merge([_spatial, _effects]),
        builder: (context, child) {
          final spatial = _spatial.value;
          final opacity = _effects.value.clamp(0.0, 1.0);
          final dx = widget.slideOffset.dx * (1.0 - spatial);
          final dy = widget.slideOffset.dy * (1.0 - spatial);
          final scale = widget.initialScale +
              (1.0 - widget.initialScale) * spatial;

          return Opacity(
            opacity: opacity,
            child: FractionalTranslation(
              translation: Offset(dx, dy),
              child: Transform.scale(
                scale: scale,
                child: child,
              ),
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Material 3 **Fade Through** transition switcher.
///
/// Outgoing content fades out cleanly over the first 35% of the transition
/// (`KomaEasing.emphasizedAccelerate`), then incoming content fades in and
/// gently scales (`0.94 -> 1.0`) with M3 spatial spring physics.
class KomaFadeThroughSwitcher extends StatelessWidget {
  const KomaFadeThroughSwitcher({
    super.key,
    required this.child,
    this.duration = KomaDurations.medium2,
    this.reverseDuration = KomaDurations.short4,
    this.initialScale = 0.94,
    this.layoutBuilder = AnimatedSwitcher.defaultLayoutBuilder,
  });

  final Widget child;
  final Duration duration;
  final Duration reverseDuration;
  final double initialScale;
  final AnimatedSwitcherLayoutBuilder layoutBuilder;

  @override
  Widget build(BuildContext context) {
    final reduced = KomaMotion.reducedOf(context);
    return AnimatedSwitcher(
      duration: reduced ? KomaDurations.short2 : duration,
      reverseDuration: reduced ? KomaDurations.short1 : reverseDuration,
      layoutBuilder: layoutBuilder,
      transitionBuilder: (child, animation) {
        if (reduced) {
          return FadeTransition(opacity: animation, child: child);
        }
        final isEntering = animation.status != AnimationStatus.reverse;
        final fadeAnim = CurvedAnimation(
          parent: animation,
          curve: isEntering
              ? const Interval(0.30, 1.0, curve: KomaEasing.emphasizedDecelerate)
              : const Interval(0.0, 0.35, curve: KomaEasing.emphasizedAccelerate),
        );
        final scaleAnim = Tween<double>(
          begin: isEntering ? initialScale : 1.0,
          end: 1.0,
        ).animate(
          CurvedAnimation(
            parent: animation,
            curve: const Interval(
              0.25,
              1.0,
              curve: KomaSpringCurves.standardDefaultSpatial,
            ),
          ),
        );
        return FadeTransition(
          opacity: fadeAnim,
          child: ScaleTransition(
            scale: scaleAnim,
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Direction of a [KomaSharedAxisSwitcher] transition.
enum KomaSharedAxisType { horizontal, vertical, scaled }

/// Material 3 **Shared Axis** transition switcher for directional navigation
/// between sibling views, tabs, or filter steps.
class KomaSharedAxisSwitcher extends StatelessWidget {
  const KomaSharedAxisSwitcher({
    super.key,
    required this.child,
    this.axis = KomaSharedAxisType.horizontal,
    this.reverse = false,
    this.duration = KomaDurations.medium2,
    this.layoutBuilder = AnimatedSwitcher.defaultLayoutBuilder,
  });

  final Widget child;
  final KomaSharedAxisType axis;
  final bool reverse;
  final Duration duration;
  final AnimatedSwitcherLayoutBuilder layoutBuilder;

  @override
  Widget build(BuildContext context) {
    final reduced = KomaMotion.reducedOf(context);
    return AnimatedSwitcher(
      duration: reduced ? KomaDurations.short2 : duration,
      layoutBuilder: layoutBuilder,
      transitionBuilder: (child, animation) {
        if (reduced) {
          return FadeTransition(opacity: animation, child: child);
        }
        final isIncoming = child.key == this.child.key;
        final dir = reverse ? -1.0 : 1.0;

        final fadeAnim = CurvedAnimation(
          parent: animation,
          curve: isIncoming
              ? const Interval(0.25, 1.0, curve: KomaEasing.emphasizedDecelerate)
              : const Interval(0.0, 0.35, curve: KomaEasing.emphasizedAccelerate),
        );

        if (axis == KomaSharedAxisType.scaled) {
          final beginScale = isIncoming
              ? (reverse ? 1.06 : 0.94)
              : (reverse ? 0.94 : 1.06);
          final scaleAnim = Tween<double>(begin: beginScale, end: 1.0).animate(
            CurvedAnimation(
              parent: animation,
              curve: KomaSpringCurves.standardDefaultSpatial,
            ),
          );
          return FadeTransition(
            opacity: fadeAnim,
            child: ScaleTransition(scale: scaleAnim, child: child),
          );
        }

        final delta = isIncoming ? 0.08 * dir : -0.08 * dir;
        final beginOffset = axis == KomaSharedAxisType.horizontal
            ? Offset(delta, 0)
            : Offset(0, delta);
        final slideAnim = Tween<Offset>(
          begin: beginOffset,
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: animation,
            curve: KomaSpringCurves.standardDefaultSpatial,
          ),
        );

        return FadeTransition(
          opacity: fadeAnim,
          child: SlideTransition(position: slideAnim, child: child),
        );
      },
      child: child,
    );
  }
}
