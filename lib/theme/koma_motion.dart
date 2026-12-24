import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// Material 3 Expressive motion tokens for Koma.
///
/// These are plain constants copied from the published Material motion spec
/// (BSD-licensed, The Flutter Authors). Keeping them local means the app gets
/// Expressive physics without depending on `material_ui`: that package is a
/// *fork* of the Material library, and adopting it would force every
/// `package:flutter/material.dart` import in the app (and every third-party
/// plugin) onto `package:material_ui/material_ui.dart` behind a compatibility
/// bridge. Motion tokens are just numbers, so the dependency buys us nothing.
///
/// Spatial springs drive position, scale, and corner radius. Effects springs
/// drive color and opacity and are critically damped so they never overshoot.
/// Standard springs settle with almost no bounce and suit utilitarian motion;
/// expressive springs overshoot and suit key interactions and hero moments.
///
/// Spec: https://m3.material.io/styles/motion/overview/specs
/// Easing: https://m3.material.io/styles/motion/easing-and-duration/tokens-specs

/// Curve-based easing tokens (Material 3 / Material 3 Expressive).
abstract final class KomaEasing {
  /// Accelerate into an exit: slow start, fast finish.
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);

  /// Decelerate into an entrance: fast start, long soft landing.
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Standard balanced easing, the default for most transitions.
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Standard accelerate for reverse transitions and exits.
  static const Curve standardAccelerate = Cubic(0.3, 0.0, 1.0, 1.0);

  /// Standard decelerate for entrances.
  static const Curve standardDecelerate = Cubic(0.0, 0.0, 0.0, 1.0);
}

/// Curve-based animation durations from the Material specification.
abstract final class KomaDurations {
  static const Duration short1 = Duration(milliseconds: 50);
  static const Duration short2 = Duration(milliseconds: 100);
  static const Duration short3 = Duration(milliseconds: 150);
  static const Duration short4 = Duration(milliseconds: 200);
  static const Duration medium1 = Duration(milliseconds: 250);
  static const Duration medium2 = Duration(milliseconds: 300);
  static const Duration medium3 = Duration(milliseconds: 350);
  static const Duration medium4 = Duration(milliseconds: 400);
  static const Duration long1 = Duration(milliseconds: 450);
  static const Duration expressiveSheetEnter = Duration(milliseconds: 460);
  static const Duration long2 = Duration(milliseconds: 500);
  static const Duration long3 = Duration(milliseconds: 550);
  static const Duration long4 = Duration(milliseconds: 600);
  static const Duration extraLong1 = Duration(milliseconds: 700);
  static const Duration extraLong2 = Duration(milliseconds: 800);
  static const Duration extraLong3 = Duration(milliseconds: 900);
  static const Duration extraLong4 = Duration(milliseconds: 1000);
}

/// Spring physics tokens from the Material specification.
///
/// Each constant is a [SpringDescription] with mass 1.0. The Material token
/// named "damping" is a damping *ratio*, not [SpringDescription.damping]; the
/// values below are already converted with
/// `ratio * 2.0 * sqrt(stiffness)`.
abstract final class KomaSprings {
  // Standard motion scheme: damping ratio 0.9 (spatial) / 1.0 (effects).

  /// Stiffness 700, ratio 0.9. Default spatial motion.
  static const SpringDescription standardDefaultSpatial = SpringDescription(
    mass: 1.0,
    stiffness: 700.0,
    damping: 47.62352359916263,
  );

  /// Stiffness 1400, ratio 0.9. Small, quick spatial motion (press-in).
  static const SpringDescription standardFastSpatial = SpringDescription(
    mass: 1.0,
    stiffness: 1400.0,
    damping: 67.34983296193096,
  );

  /// Stiffness 300, ratio 0.9. Large, slow spatial motion.
  static const SpringDescription standardSlowSpatial = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 31.176914536239796,
  );

  /// Stiffness 1600, ratio 1.0. Default effects motion (color, opacity).
  static const SpringDescription standardDefaultEffects = SpringDescription(
    mass: 1.0,
    stiffness: 1600.0,
    damping: 80.0,
  );

  /// Stiffness 3800, ratio 1.0. Fast effects motion.
  static const SpringDescription standardFastEffects = SpringDescription(
    mass: 1.0,
    stiffness: 3800.0,
    damping: 123.28828005937953,
  );

  /// Stiffness 800, ratio 1.0. Slow effects motion.
  static const SpringDescription standardSlowEffects = SpringDescription(
    mass: 1.0,
    stiffness: 800.0,
    damping: 56.568542494923804,
  );

  // Expressive motion scheme: damping ratio 0.8 / 0.6 (spatial), 1.0 (effects).

  /// Stiffness 380, ratio 0.8. Default expressive spatial motion.
  static const SpringDescription expressiveDefaultSpatial = SpringDescription(
    mass: 1.0,
    stiffness: 380.0,
    damping: 31.189741903388683,
  );

  /// Stiffness 800, ratio 0.6. Quick expressive bounce (press-release).
  static const SpringDescription expressiveFastSpatial = SpringDescription(
    mass: 1.0,
    stiffness: 800.0,
    damping: 33.94112549695428,
  );

  /// Stiffness 200, ratio 0.8. Large, slow expressive spatial motion.
  static const SpringDescription expressiveSlowSpatial = SpringDescription(
    mass: 1.0,
    stiffness: 200.0,
    damping: 22.627416997969522,
  );

  /// Stiffness 1600, ratio 1.0. Default expressive effects motion.
  static const SpringDescription expressiveDefaultEffects = SpringDescription(
    mass: 1.0,
    stiffness: 1600.0,
    damping: 80.0,
  );

  /// Stiffness 3800, ratio 1.0. Fast expressive effects motion.
  static const SpringDescription expressiveFastEffects = SpringDescription(
    mass: 1.0,
    stiffness: 3800.0,
    damping: 123.28828005937953,
  );

  /// Stiffness 800, ratio 1.0. Slow expressive effects motion.
  static const SpringDescription expressiveSlowEffects = SpringDescription(
    mass: 1.0,
    stiffness: 800.0,
    damping: 56.568542494923804,
  );
}

/// Drives an [AnimationController] with a Material spring instead of a
/// fixed-duration curve.
///
/// [SpringSimulation] starts from the controller's current value, and the
/// initial velocity defaults to the controller's live velocity, so an
/// interrupted press, scroll, or tab change continues physically from where
/// it is instead of restarting a curve from a dead stop.
///
/// The returned [TickerFuture] completes when the simulation settles or is
/// cancelled. Callers that read the controller as a layout factor and need an
/// exact resting value should snap on `whenCompleteOrCancel` (the Continue FAB
/// does this to keep its collapsed width at exactly 56dp): a simulation stops
/// inside its tolerance, not exactly on the target.
///
/// The controller clamps to its bounds on every tick, so a site that wants
/// visible overshoot must either raise [AnimationController.upperBound] or map
/// the value into a range with headroom.
extension KomaSpringMotion on AnimationController {
  TickerFuture springTo(
    double target, {
    required SpringDescription spring,
    double? velocity,
  }) {
    return animateWith(
      SpringSimulation(spring, value, target, velocity ?? this.velocity),
    );
  }
}

/// Reduced-motion helper honoring platform accessibility preferences.
abstract final class KomaMotion {
  /// Returns true when the user has enabled "Remove animations" / reduced motion.
  static bool reducedOf(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// Bridges a physical [SpringDescription] into Flutter's [Curve] API so
/// curve-driven primitives (`PageRoute`, `AnimationStyle`, `AnimatedSwitcher`,
/// `showGeneralDialog`, `AnimatedRotation`) run authentic Material 3 spring
/// physics instead of cubic approximations.
///
/// [durationSeconds] should match the spring's natural settling window so the
/// curve approaches `1.0` smoothly without snapping at `t = 1.0`.
class KomaSpringCurve extends Curve {
  const KomaSpringCurve(
    this.spring, {
    this.durationSeconds = 0.45,
  });

  final SpringDescription spring;
  final double durationSeconds;

  @override
  double transformInternal(double t) {
    final sim = SpringSimulation(spring, 0.0, 1.0, 0.0);
    return sim.x(t * durationSeconds);
  }
}

/// Pre-tuned [KomaSpringCurve] tokens paired with their natural settling
/// windows for curve-driven Flutter APIs.
abstract final class KomaSpringCurves {
  /// Quick expressive bounce (pills, toggles, small chrome).
  static const KomaSpringCurve expressiveFastSpatial = KomaSpringCurve(
    KomaSprings.expressiveFastSpatial,
    durationSeconds: 0.38,
  );

  /// Default expressive spatial motion (dialogs, sheets, floating bars).
  static const KomaSpringCurve expressiveDefaultSpatial = KomaSpringCurve(
    KomaSprings.expressiveDefaultSpatial,
    durationSeconds: 0.46,
  );

  /// Large expressive spatial motion.
  static const KomaSpringCurve expressiveSlowSpatial = KomaSpringCurve(
    KomaSprings.expressiveSlowSpatial,
    durationSeconds: 0.62,
  );

  /// Brisk utilitarian spatial motion (full-screen routes, HUD bars).
  static const KomaSpringCurve standardDefaultSpatial = KomaSpringCurve(
    KomaSprings.standardDefaultSpatial,
    durationSeconds: 0.34,
  );

  /// Fast utilitarian spatial motion (quick exits / collapses).
  static const KomaSpringCurve standardFastSpatial = KomaSpringCurve(
    KomaSprings.standardFastSpatial,
    durationSeconds: 0.24,
  );

  /// Critically-damped effects curve (opacity, color) — never overshoots.
  static const KomaSpringCurve expressiveDefaultEffects = KomaSpringCurve(
    KomaSprings.expressiveDefaultEffects,
    durationSeconds: 0.22,
  );
}
