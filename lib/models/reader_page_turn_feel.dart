import 'package:flutter/animation.dart';

/// Page-turn snap physics & easing preset for paged reader modes.
///
/// - [smooth]: default silky glide tuned for 60Hz screens — cubic ease-out
///   deceleration (`1 - (1 - t)^3`) with a 260 ms settle floor so slow
///   releases and brisk flicks never feel abrupt or teleport across the screen.
/// - [snappy]: faster Mihon / AndroidX `ViewPager` quintic snap
///   (`(t - 1)^5 + 1`) for users who prefer rapid page turns.
enum ReaderPageTurnFeel {
  smooth,
  snappy;

  String get label => switch (this) {
        ReaderPageTurnFeel.smooth => 'Smooth',
        ReaderPageTurnFeel.snappy => 'Snappy',
      };

  String get description => switch (this) {
        ReaderPageTurnFeel.smooth => 'Silky glide with gentle deceleration',
        ReaderPageTurnFeel.snappy => 'Faster Mihon-style quintic snap',
      };

  /// Polynomial ease-out exponent used by `ViewPagerQuinticSimulation`:
  /// `3` = cubic (`1 - (1 - t)^3`), `5` = quintic (`(t - 1)^5 + 1`).
  int get curveExponent => switch (this) {
        ReaderPageTurnFeel.smooth => 3,
        ReaderPageTurnFeel.snappy => 5,
      };

  /// Duration used when turning pages via tap edges or volume keys.
  Duration get tapTurnDuration => switch (this) {
        ReaderPageTurnFeel.smooth => const Duration(milliseconds: 270),
        ReaderPageTurnFeel.snappy => const Duration(milliseconds: 200),
      };

  /// Curve used when turning pages via tap edges or volume keys.
  Curve get tapTurnCurve => switch (this) {
        ReaderPageTurnFeel.smooth => Curves.easeOutCubic,
        ReaderPageTurnFeel.snappy => const _QuinticEaseOutCurve(),
      };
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
