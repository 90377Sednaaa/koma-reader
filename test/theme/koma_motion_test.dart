import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/koma_motion.dart';

void main() {
  /// Lowest point reached by a 1 -> 0 spring over its first second.
  double overshoot(SpringDescription spring) {
    final simulation = SpringSimulation(spring, 1, 0, 0);
    var lowest = 1.0;
    for (var t = 0.0; t <= 1.0; t += 0.002) {
      lowest = math.min(lowest, simulation.x(t));
    }
    return lowest;
  }

  group('KomaSprings', () {
    test('token constants match the published Material specification', () {
      expect(KomaSprings.standardDefaultSpatial.stiffness, 700.0);
      expect(
        KomaSprings.standardDefaultSpatial.damping,
        closeTo(47.62352359916263, 1e-9),
      );
      expect(KomaSprings.expressiveDefaultSpatial.stiffness, 380.0);
      expect(KomaSprings.expressiveFastSpatial.stiffness, 800.0);
      expect(KomaSprings.expressiveFastSpatial.damping,
          closeTo(33.94112549695428, 1e-9));
      for (final spring in <SpringDescription>[
        KomaSprings.standardDefaultSpatial,
        KomaSprings.standardFastSpatial,
        KomaSprings.standardSlowSpatial,
        KomaSprings.standardDefaultEffects,
        KomaSprings.standardFastEffects,
        KomaSprings.standardSlowEffects,
        KomaSprings.expressiveDefaultSpatial,
        KomaSprings.expressiveFastSpatial,
        KomaSprings.expressiveSlowSpatial,
        KomaSprings.expressiveDefaultEffects,
        KomaSprings.expressiveFastEffects,
        KomaSprings.expressiveSlowEffects,
      ]) {
        expect(spring.mass, 1.0);
        expect(spring.stiffness, greaterThan(0.0));
        expect(spring.damping, greaterThan(0.0));
      }
    });

    test('standard fast spatial is snappy with negligible bounce', () {
      expect(overshoot(KomaSprings.standardFastSpatial), greaterThan(-0.01));
    });

    test('expressive fast spatial bounces past the target', () {
      expect(overshoot(KomaSprings.expressiveFastSpatial), lessThan(-0.05));
    });

    test('effects springs are critically damped and never overshoot', () {
      expect(overshoot(KomaSprings.standardDefaultEffects),
          greaterThanOrEqualTo(-0.002));
      expect(overshoot(KomaSprings.expressiveSlowEffects),
          greaterThanOrEqualTo(-0.002));
    });

    test('every spatial spring settles at its target', () {
      for (final spring in <SpringDescription>[
        KomaSprings.standardDefaultSpatial,
        KomaSprings.standardFastSpatial,
        KomaSprings.standardSlowSpatial,
        KomaSprings.expressiveDefaultSpatial,
        KomaSprings.expressiveFastSpatial,
        KomaSprings.expressiveSlowSpatial,
      ]) {
        final simulation = SpringSimulation(spring, 1, 0, 0);
        expect(simulation.x(4.0), closeTo(0.0, 0.001), reason: '$spring');
        expect(simulation.dx(4.0).abs(), lessThan(0.01), reason: '$spring');
      }
    });
  });

  group('KomaEasing', () {
    test('emphasized decelerate front-loads, accelerate back-loads', () {
      expect(KomaEasing.emphasizedDecelerate.transform(0.25), greaterThan(0.25));
      expect(KomaEasing.emphasizedAccelerate.transform(0.25), lessThan(0.25));
      expect(KomaEasing.standard.transform(0.25), greaterThan(0.25));
    });

    test('curves are bounded and finish at 1', () {
      for (final curve in <Object>[
        KomaEasing.emphasizedAccelerate,
        KomaEasing.emphasizedDecelerate,
        KomaEasing.standard,
        KomaEasing.standardAccelerate,
        KomaEasing.standardDecelerate,
      ]) {
        final transform = (curve as Curve).transform;
        for (var t = 0.0; t <= 1.0; t += 0.05) {
          expect(transform(t), greaterThanOrEqualTo(-0.001));
          expect(transform(t), lessThanOrEqualTo(1.001));
        }
        expect(transform(1.0), closeTo(1.0, 1e-9));
      }
    });
  });

  group('KomaDurations', () {
    test('short4 is the 200ms fade used by route transitions', () {
      expect(KomaDurations.short4, const Duration(milliseconds: 200));
      expect(KomaDurations.short3, const Duration(milliseconds: 150));
      expect(KomaDurations.medium4, const Duration(milliseconds: 400));
    });
  });

  group('KomaSpringMotion', () {
    testWidgets('springTo drives a controller to its target', (tester) async {
      final controller = AnimationController(vsync: const TestVSync());
      addTearDown(controller.dispose);

      controller.value = 0.0;
      unawaited(controller.springTo(1.0, spring: KomaSprings.standardFastSpatial));
      await tester.pump();
      expect(controller.isAnimating, isTrue);

      await tester.pump(const Duration(seconds: 1));
      expect(controller.isAnimating, isFalse);
      expect(controller.value, closeTo(1.0, 0.001));
    });

    testWidgets('springTo keeps the hand-off velocity, so it overshoots',
        (tester) async {
      final controller = AnimationController(
        vsync: const TestVSync(),
        upperBound: 2.0,
      );
      addTearDown(controller.dispose);

      controller.value = 0.5;
      unawaited(controller.springTo(
        1.0,
        spring: KomaSprings.expressiveDefaultSpatial,
        velocity: 6.0,
      ));

      // The peak of a ratio-0.8 spring lands around 200ms in.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        controller.value,
        greaterThan(1.0),
        reason: 'a live velocity must carry the controller past the target',
      );

      await tester.pump(const Duration(seconds: 2));
      expect(controller.value, closeTo(1.0, 0.002));
    });
  });
}
