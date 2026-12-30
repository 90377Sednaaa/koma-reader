import 'package:flutter/animation.dart';

/// Page-turn snap physics & easing preset for paged reader modes.
///
/// Each preset uses a distinct pure ease-out polynomial curve with zero
/// overshoot, zero mid-flight braking, and zero landing jerk (`f''(1) = 0`):
/// - [smooth]: Exact Mihon / AndroidX `ViewPager` quintic `(t - 1)^5 + 1`
///   glide (`120–600 ms` velocity-scaled, `220 ms` tap turns).
/// - [balanced]: Fluid quartic ease-out `1 - (1 - t)^4` (`100–380 ms`
///   velocity-scaled, `175 ms` tap turns) sitting cleanly between Mihon's
///   long feathering tail and rapid-flip snapping.
/// - [snappy]: Rapid-flip cubic ease-out `1 - (1 - t)^3` (`75–210 ms`
///   velocity-scaled, `115 ms` tap turns) for brisk, immediate page turns.
enum ReaderPageTurnFeel {
  smooth,
  balanced,
  snappy;

  String get label => switch (this) {
        ReaderPageTurnFeel.smooth => 'Smooth',
        ReaderPageTurnFeel.balanced => 'Balanced',
        ReaderPageTurnFeel.snappy => 'Snappy',
      };

  String get description => switch (this) {
        ReaderPageTurnFeel.smooth =>
          'Exact Mihon ViewPager quintic glide with velvety feathering settle',
        ReaderPageTurnFeel.balanced =>
          'Fluid quartic ease-out glide with balanced settle speed',
        ReaderPageTurnFeel.snappy =>
          'Crisp, rapid-flip cubic page snap with short deceleration',
      };

  /// Polynomial ease-out exponent used by `ViewPagerQuinticSimulation`:
  /// - [smooth]: `5` (exact Mihon / AndroidX `ViewPager` quintic `(t - 1)^5 + 1`)
  /// - [balanced]: `4` (fluid quartic ease-out `1 - (1 - t)^4`)
  /// - [snappy]: `3` (crisp cubic ease-out `1 - (1 - t)^3`)
  int get curveExponent => switch (this) {
        ReaderPageTurnFeel.smooth => 5,
        ReaderPageTurnFeel.balanced => 4,
        ReaderPageTurnFeel.snappy => 3,
      };

  /// Duration used when turning pages via tap edges or volume keys.
  Duration get tapTurnDuration => switch (this) {
        ReaderPageTurnFeel.smooth => const Duration(milliseconds: 220),
        ReaderPageTurnFeel.balanced => const Duration(milliseconds: 175),
        ReaderPageTurnFeel.snappy => const Duration(milliseconds: 115),
      };

  /// Curve used when turning pages via tap edges or volume keys, matching each
  /// preset's ballistic polynomial ease-out.
  Curve get tapTurnCurve => switch (this) {
        ReaderPageTurnFeel.smooth => const _PowerEaseOutCurve(5),
        ReaderPageTurnFeel.balanced => const _PowerEaseOutCurve(4),
        ReaderPageTurnFeel.snappy => const _PowerEaseOutCurve(3),
      };
}

class _PowerEaseOutCurve extends Curve {
  const _PowerEaseOutCurve(this.exponent);

  final int exponent;

  @override
  double transformInternal(double t) {
    final rem = 1.0 - t;
    var pow = 1.0;
    for (var i = 0; i < exponent; i++) {
      pow *= rem;
    }
    return 1.0 - pow;
  }
}

ReaderPageTurnFeel readerPageTurnFeelFromName(String? raw) {
  if (raw == null || raw.isEmpty) return ReaderPageTurnFeel.smooth;
  for (final value in ReaderPageTurnFeel.values) {
    if (value.name == raw) return value;
  }
  return ReaderPageTurnFeel.smooth;
}
