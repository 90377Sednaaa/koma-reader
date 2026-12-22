import 'package:material_ui/material_ui.dart';

import 'brand_logo.dart';

/// Pulsing app-logo loader - the branded "opening a book" state used while
/// the reader loads chapters/pages. Pure scale pulse, no background glow,
/// so it stays clean on any backdrop.
class PulsingBrandLoader extends StatefulWidget {
  const PulsingBrandLoader({super.key, this.size = 84});

  final double size;

  @override
  State<PulsingBrandLoader> createState() => _PulsingBrandLoaderState();
}

class _PulsingBrandLoaderState extends State<PulsingBrandLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_c.value);
        return Transform.scale(
          scale: 0.94 + 0.07 * t,
          child: child,
        );
      },
      child: BrandLogo(size: widget.size),
    );
  }
}

/// Three brand-colored dots bouncing in a wave - the button/busy indicator.
class DotsLoader extends StatefulWidget {
  const DotsLoader({
    super.key,
    this.dotSize = 7,
    this.color = Colors.white,
    this.gap = 5,
  });

  final double dotSize;
  final double gap;
  final Color color;

  @override
  State<DotsLoader> createState() => _DotsLoaderState();
}

class _DotsLoaderState extends State<DotsLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        Widget dot(int index) {
          // Staggered sine-ish wave: each dot peaks slightly after the last.
          final phase = (_c.value - index * 0.18) % 1.0;
          final lift = Curves.easeOutBack.transform(phase.clamp(0.0, 1.0));
          return Transform.translate(
            offset: Offset(0, -5 * lift),
            child: Opacity(
              // easeOutBack overshoots past 1.0 - clamp keeps Opacity legal.
              opacity: (0.45 + 0.55 * lift).clamp(0.0, 1.0),
              child: Container(
                width: widget.dotSize,
                height: widget.dotSize,
                margin: EdgeInsets.symmetric(horizontal: widget.gap / 2),
                decoration: BoxDecoration(
                  color: widget.color,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (var i = 0; i < 3; i++) dot(i)],
        );
      },
    );
  }
}
