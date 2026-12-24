import 'package:flutter/animation.dart';

/// Page-turn snap physics & easing preset for paged reader modes.
///
/// Both presets use AndroidX `ViewPager` / Mihon `DirectionalViewPager`'s
/// quintic ease-out (`(t - 1)^5 + 1`), which enters at full glide speed and
/// feathers smoothly into a dead stop with zero bounce:
/// - [smooth]: default silky glide with a longer 340–600 ms settle window and
///   360 ms tap turns so the feathering tail feels liquid-smooth on 60Hz panels.
/// - [snappy]: brisk Mihon-style settle (`16–600 ms` velocity-scaled, 200 ms
///   tap turns) for rapid page flipping.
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
