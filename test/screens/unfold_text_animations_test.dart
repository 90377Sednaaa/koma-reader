import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_text_animations.dart';

void main() {
  group('KomaShinyText', () {
    testWidgets('renders text with ShaderMask gradient shimmer', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KomaShinyText(
              'TOP MANGA.',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
          ),
        ),
      );

      expect(find.text('TOP MANGA.'), findsOneWidget);
      expect(find.byType(ShaderMask), findsOneWidget);

      // Pump a few frames to verify animation runs without exceptions
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 500));
    });
  });

  group('KomaBlurText', () {
    testWidgets('splits text into words and renders them with animated blur', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KomaBlurText(
              'YOUR TIME IN PANELS.',
              style: TextStyle(fontSize: 28, color: Colors.white),
            ),
          ),
        ),
      );

      // Verify words are rendered
      expect(find.textContaining('YOUR'), findsOneWidget);
      expect(find.textContaining('PANELS.'), findsOneWidget);

      // Pump to completion
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.textContaining('YOUR'), findsOneWidget);
    });
  });

  group('KomaDecryptedText', () {
    testWidgets('scrambles and resolves into target text', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KomaDecryptedText(
              target: 'Chainsaw Man',
              style: TextStyle(fontSize: 20, color: Colors.white),
              duration: Duration(milliseconds: 300),
            ),
          ),
        ),
      );

      // Initially renders some text
      expect(find.byType(KomaDecryptedText), findsOneWidget);

      // Pump past duration to ensure full resolution to target
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Chainsaw Man'), findsOneWidget);
    });
  });

  group('KomaRollingCounter', () {
    testWidgets('smoothly counts up to target integer', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KomaRollingCounter(
              target: 342,
              style: TextStyle(fontSize: 32, color: Colors.white),
              duration: Duration(milliseconds: 400),
            ),
          ),
        ),
      );

      // Pump through animation
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('342'), findsOneWidget);
    });

    testWidgets('formats decimals and suffixes correctly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KomaRollingCounter(
              target: 28.5,
              decimalPlaces: 1,
              suffix: ' HRS',
              style: TextStyle(fontSize: 28, color: Colors.white),
              duration: Duration(milliseconds: 300),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('28.5 HRS'), findsOneWidget);
    });
  });
}
