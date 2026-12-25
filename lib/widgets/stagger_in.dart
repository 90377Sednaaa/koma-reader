import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Entrance animation: children fade in with a per-item delay. Wrap
/// list/grid items to get a staggered cascade.
///
/// The animation is a plain [FadeTransition] over a [RepaintBoundary]: the
/// card inside is built ONCE and only re-composited, and the boundary keeps
/// the fade off the card's own raster. With twenty cards on screen that is
/// the difference between repainting the grid and repainting one card.
///
/// A slide was tried here and cut: the covers visibly jumped up from the
/// bottom edge, which read as a glitch rather than an entrance.
class StaggerIn extends StatefulWidget {
  const StaggerIn({
    super.key,
    required this.index,
    required this.child,
    this.delayStep = const Duration(milliseconds: 55),
    this.railRise = false,
  });

  final int index;
  final Widget child;
  final Duration delayStep;

  /// Horizontal rail fast-swipe entrance: only staggers the initial viewport
  /// items (0..3) and animates off-screen cards immediately on reveal with a
  /// subtle upward glide + fade so skeleton/cover cards rise cleanly when
  /// swiping quickly left or right.
  final bool railRise;

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn>
    with SingleTickerProviderStateMixin {
  /// How long one item's own animation runs.
  static const _fadeDuration = Duration(milliseconds: 420);
  static const _railRiseDuration = Duration(milliseconds: 240);

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.railRise ? _railRiseDuration : _fadeDuration,
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.08),
    end: Offset.zero,
  ).animate(_fade);

  Timer? _delay;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1.0;
      return;
    }
    final Duration delay;
    if (widget.railRise) {
      delay = widget.index <= 3
          ? Duration(milliseconds: 40 * widget.index)
          : Duration.zero;
    } else {
      delay = widget.delayStep * widget.index.clamp(0, 8);
    }
    if (delay == Duration.zero) {
      _c.forward();
    } else {
      _delay = Timer(delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = RepaintBoundary(child: widget.child);
    if (widget.railRise) {
      return FadeTransition(
        opacity: _fade,
        child: SlideTransition(
          position: _slide,
          child: content,
        ),
      );
    }
    return FadeTransition(
      opacity: _fade,
      child: content,
    );
  }
}
