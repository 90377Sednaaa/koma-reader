import 'package:flutter/animation.dart';

/// Page-turn snap physics & easing preset for paged reader modes.
///
/// All presets use a velocity-matched quintic ease-out (`(t - 1)^5 + 1` tail)
/// with continuous velocity scaling and zero overshoot:
/// - [smooth]: silky 320–560 ms glide (360 ms tap turns).
/// - [balanced]: crisp 220–400 ms mid-speed glide (260 ms tap turns).
/// - [snappy]: taut 150–260 ms snap (200 ms tap turns) without slow-release
///   stalls or 1-frame teleports.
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
          'Slower, silky glide with a gentle Mihon deceleration tail',
        ReaderPageTurnFeel.balanced =>
          'Crisp mid-speed glide with a shorter Mihon deceleration tail',
        ReaderPageTurnFeel.snappy => 'Faster, brisker page snap',
      };

  /// Polynomial ease-out exponent used by `ViewPagerQuinticSimulation`.
  /// All presets use Mihon's quintic `(t - 1)^5 + 1` feathering curve,
  /// differentiated by their settle duration window.
  int get curveExponent => 5;

  /// Duration used when turning pages via tap edges or volume keys.
  Duration get tapTurnDuration => switch (this) {
        ReaderPageTurnFeel.smooth => const Duration(milliseconds: 360),
        ReaderPageTurnFeel.balanced => const Duration(milliseconds: 260),
        ReaderPageTurnFeel.snappy => const Duration(milliseconds: 200),
      };

  /// Curve used when turning pages via tap edges or volume keys.
  Curve get tapTurnCurve => const _QuinticEaseOutCurve();
}

class _QuinticEaseOutCurve extends Curve {
  const _QuinticEaseOutCurve();

  @override
  double transformInternal(double t) {
    final s = t - 1.0;
    return s * s * s * s * s + 1.0;
  }
}

ReaderPageTurnFeel readerPageTurnFeelFromName(String? raw) {
  if (raw == null || raw.isEmpty) return ReaderPageTurnFeel.smooth;
  for (final value in ReaderPageTurnFeel.values) {
    if (value.name == raw) return value;
  }
  return ReaderPageTurnFeel.smooth;
}
