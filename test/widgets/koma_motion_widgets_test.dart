import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/koma_motion.dart';
import 'package:koma/widgets/glass/koma_glass_dialog.dart';
import 'package:koma/widgets/koma_motion_widgets.dart';

void main() {
  group('KomaSpringCurve', () {
    test('expressive spatial curves start at 0, overshoot slightly, and settle near 1',
        () {
      const curve = KomaSpringCurves.expressiveFastSpatial;
      expect(curve.transform(0.0), 0.0);
      expect(curve.transform(1.0), 1.0);

      double peak = 0.0;
      for (int i = 1; i < 100; i++) {
        final v = curve.transform(i / 100.0);
        if (v > peak) peak = v;
      }
      // Expressive fast spatial (damping ratio 0.6) exhibits noticeable overshoot.
      expect(peak, greaterThan(1.02));
      expect(curve.transform(0.95), closeTo(1.0, 0.03));
    });

    test('critically-damped effects curve never overshoots [0, 1]', () {
      const curve = KomaSpringCurves.expressiveDefaultEffects;
      expect(curve.transform(0.0), 0.0);
      expect(curve.transform(1.0), 1.0);
      for (int i = 0; i <= 100; i++) {
        final v = curve.transform(i / 100.0);
        expect(v, inInclusiveRange(0.0, 1.0001));
      }
    });
  });

  group('KomaSpringPresence', () {
    testWidgets('handles rapid mid-flight visibility reversals and pointer ignoring',
        (tester) async {
      var visible = false;
      var tapped = 0;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  setHostState = setState;
                  return KomaSpringPresence(
                    visible: visible,
                    child: ElevatedButton(
                      onPressed: () => tapped++,
                      child: const Text('Action'),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

      // Hidden: taps are ignored.
      await tester.tap(find.text('Action'), warnIfMissed: false);
      expect(tapped, 0);

      // Enter -> reverse mid-flight -> enter again -> settle.
      setHostState(() => visible = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      setHostState(() => visible = false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));

      setHostState(() => visible = true);
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Action'));
      expect(tapped, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('animateOnMount springs in from hidden on first mount',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(
            body: KomaSpringPresence(
              visible: true,
              animateOnMount: true,
              child: Text('Mounted'),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Mounted'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('KomaFadeThroughSwitcher & KomaSharedAxisSwitcher', () {
    testWidgets('KomaFadeThroughSwitcher swaps children cleanly',
        (tester) async {
      var showSecond = false;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return KomaFadeThroughSwitcher(
                  child: showSecond
                      ? const Text('Second', key: ValueKey('second'))
                      : const Text('First', key: ValueKey('first')),
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('First'), findsOneWidget);
      setHostState(() => showSecond = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('KomaSharedAxisSwitcher supports horizontal, vertical, and scaled axes',
        (tester) async {
      for (final axis in KomaSharedAxisType.values) {
        var step = 0;
        late StateSetter setHostState;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  setHostState = setState;
                  return KomaSharedAxisSwitcher(
                    axis: axis,
                    child: Text('Step $step', key: ValueKey(step)),
                  );
                },
              ),
            ),
          ),
        );

        setHostState(() => step = 1);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('Step 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('Route & modal spring transitions', () {
    testWidgets('KomaSharedAxisPageTransitionsBuilder pushes and pops smoothly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          body: Center(child: Text('Second Route')),
                        ),
                      ),
                    );
                  },
                  child: const Text('Push'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Push'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Simple fade-in / fade-out: FadeTransition only, no Scale or Slide.
      expect(
        find.ancestor(
          of: find.text('Second Route'),
          matching: find.byType(FadeTransition),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.text('Second Route'),
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.text('Second Route'),
          matching: find.byType(SlideTransition),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(find.text('Second Route'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(find.text('Push'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('showKomaGlassDialog opens and dismisses with M3 spring transition',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  showKomaGlassDialog<void>(
                    context: context,
                    title: 'Confirm',
                    content: const Text('Spring dialog body'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      ),
                    ],
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(find.text('Spring dialog body'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Spring dialog body'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
