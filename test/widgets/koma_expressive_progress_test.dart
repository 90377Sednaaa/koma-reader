import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/koma_expressive_progress.dart';

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(body: Center(child: child)),
    );
  }

  group('KomaExpressiveProgressDefaults', () {
    test('determinate amplitude tapers to 0 at endpoints and peaks mid-range',
        () {
      expect(KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(0.0),
          0.0);
      expect(KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(0.5),
          1.0);
      expect(KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(1.0),
          0.0);
      expect(
        KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(0.07),
        inExclusiveRange(0.0, 1.0),
      );
      expect(
        KomaExpressiveProgressDefaults.defaultDeterminateAmplitude(0.93),
        inExclusiveRange(0.0, 1.0),
      );
    });
  });

  group('KomaCircularProgressIndicator', () {
    testWidgets('renders indeterminate wavy spinner and animates cleanly',
        (tester) async {
      await tester.pumpWidget(
        wrap(const KomaCircularProgressIndicator(semanticsLabel: 'Loading')),
      );

      expect(find.byType(KomaCircularProgressIndicator), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders determinate progress and updates value smoothly',
        (tester) async {
      double value = 0.25;
      late StateSetter setHostState;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return KomaCircularProgressIndicator(
                value: value,
                size: 36,
              );
            },
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      setHostState(() => value = 1.0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders flat variant without exceptions', (tester) async {
      await tester.pumpWidget(
        wrap(
          const KomaCircularProgressIndicator(
            value: 0.6,
            wavy: false,
            size: 24,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });
  });

  group('KomaLinearProgressIndicator', () {
    testWidgets('renders wavy determinate indicator with wave headroom',
        (tester) async {
      await tester.pumpWidget(
        wrap(
          const SizedBox(
            width: 240,
            child: KomaLinearProgressIndicator(
              value: 0.5,
              minHeight: 4,
              semanticsLabel: 'Download progress',
            ),
          ),
        ),
      );

      final box = tester.getSize(find.byType(KomaLinearProgressIndicator));
      // Wavy mode adds 2 * amplitude headroom above minHeight so crests never clip.
      expect(box.height, greaterThan(4.0));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders flat determinate indicator at exact minHeight',
        (tester) async {
      await tester.pumpWidget(
        wrap(
          const SizedBox(
            width: 240,
            child: KomaLinearProgressIndicator(
              value: 0.7,
              wavy: false,
              minHeight: 5,
            ),
          ),
        ),
      );

      final box = tester.getSize(find.byType(KomaLinearProgressIndicator));
      expect(box.height, 5.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders indeterminate wavy linear indicator smoothly',
        (tester) async {
      await tester.pumpWidget(
        wrap(
          const SizedBox(
            width: 240,
            child: KomaLinearProgressIndicator(),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    });
  });
}
