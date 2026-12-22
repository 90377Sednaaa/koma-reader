import 'package:material_ui/material_ui.dart';

/// Staggered upward rise-and-fade entrance transition matching prototype anim/anim2/anim3.
class UnfoldSlideEntrance extends StatefulWidget {
  const UnfoldSlideEntrance({
    super.key,
    required this.child,
    this.tier = 1,
    this.triggerKey,
  });

  final Widget child;

  /// Tier 1: 560ms, 0ms delay (anim)
  /// Tier 2: 620ms, 80ms delay (anim2)
  /// Tier 3: 680ms, 160ms delay (anim3)
  final int tier;

  /// When this key changes (e.g. active slide index), the entrance restarts.
  final Object? triggerKey;

  @override
  State<UnfoldSlideEntrance> createState() => _UnfoldSlideEntranceState();
}

class _UnfoldSlideEntranceState extends State<UnfoldSlideEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _offset;

  static const Cubic _easeCurve = Cubic(0.16, 1.0, 0.3, 1.0);

  @override
  void initState() {
    super.initState();
    final int durationMs =
        widget.tier == 1 ? 560 : (widget.tier == 2 ? 620 : 680);
    final int delayMs = widget.tier == 1 ? 0 : (widget.tier == 2 ? 80 : 160);
    final int totalMs = durationMs + delayMs;

    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalMs),
    );

    final double startFraction = (delayMs / totalMs).clamp(0.0, 1.0);
    final CurvedAnimation curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(startFraction, 1.0, curve: _easeCurve),
    );

    _opacity = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _offset = Tween<Offset>(
      begin: const Offset(0, 20),
      end: Offset.zero,
    ).animate(curved);

    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant UnfoldSlideEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.triggerKey != widget.triggerKey) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        return Opacity(
          opacity: _opacity.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: _offset.value,
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
