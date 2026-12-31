import 'package:flutter/animation.dart';

/// Page-turn snap physics & easing preset for paged reader modes.
///
/// Uses a hybrid motion model:
/// - **Finger swipes** run a velocity-continuous, critically-damped
///   `PageSnapSpringSimulation` (`ratio >= 1.0`, zero bounce/overshoot) so the
///   page always leaves your thumb at its exact 1:1 release velocity without
///   any lift-off lurch, differentiated by spring stiffness:
///   - [smooth]: `stiffness = 240`, `ratio = 1.00` (velvety, unhurried glide).
///   - [balanced]: `stiffness = 380`, `ratio = 1.00` (fluid, responsive glide).
///   - [snappy]: `stiffness = 650`, `ratio = 1.00` (crisp, tight lock-in).
/// - **Tap-zone & volume-key turns** (zero initial finger velocity) use pure
///   polynomial ease-out curves (`quintic` 220 ms / `quartic` 175 ms /
///   `cubic` 115 ms).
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

  /// Base spring stiffness (`mass = 1.0`) for finger-swipe page snaps.
  double get springStiffness => switch (this) {
        ReaderPageTurnFeel.smooth => 240.0,
        ReaderPageTurnFeel.balanced => 380.0,
        ReaderPageTurnFeel.snappy => 650.0,
      };

  /// Critically-damped (`1.0`) damping ratio for finger-swipe page snaps,
  /// giving the fastest zero-overshoot settle without an overdamped tail.
  double get springDampingRatio => 1.0;

  /// Polynomial ease-out exponent used by tap/volume turns and
  /// `ViewPagerQuinticSimulation`:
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
