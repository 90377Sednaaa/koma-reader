import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_ambient_glow.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/widgets/unfold_home_banner.dart';

void main() {
  testWidgets('UnfoldHomeBanner renders extrabold KOMA UNFOLD headline without sparkle icon', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfoldHomeBanner(
            period: UnfoldPeriod.monthly(year: 2026, month: 10),
            data: null,
            onWatch: () {},
            onDismiss: () {},
          ),
        ),
      ),
    );

    // Header text is present
    expect(find.text('KOMA UNFOLD'), findsOneWidget);

    // Sparkle icon is NOT present
    expect(find.byIcon(Icons.auto_awesome), findsNothing);

    // Typography is extrabold (w900) and spacious
    final textWidget = tester.widget<Text>(find.text('KOMA UNFOLD'));
    expect(textWidget.style?.fontWeight, FontWeight.w900);
    expect(textWidget.style?.fontFamily, 'Poppins',
        reason: 'the banner uses the bundled brand face, not a runtime fetch');
    expect(textWidget.style?.letterSpacing, greaterThanOrEqualTo(1.5));
    expect(textWidget.style?.fontSize, greaterThanOrEqualTo(14.0));
  });

  testWidgets('pausing the banner freezes its shader background',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfoldHomeBanner(
            period: UnfoldPeriod.monthly(year: 2026, month: 10),
            data: null,
            isPaused: true,
            onWatch: () {},
            onDismiss: () {},
          ),
        ),
      ),
    );

    final background = tester.widget<UnfoldAmbientGlow>(
      find.byType(UnfoldAmbientGlow),
    );
    expect(background.isPaused, isTrue,
        reason: 'an offstage Home tab must not repaint the shader');
  });
}
