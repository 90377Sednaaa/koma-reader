import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_ambient_glow.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/widgets/unfold_home_banner.dart';

void main() {
  testWidgets('UnfoldHomeBanner renders monthly recap without View Recap button and uses dynamic glow',
      (tester) async {
    final period = UnfoldPeriod.monthly(year: 2026, month: 10);
    bool watched = false;
    bool dismissed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfoldHomeBanner(
            period: period,
            onWatch: () => watched = true,
            onDismiss: () => dismissed = true,
          ),
        ),
      ),
    );

    expect(find.text('Oct 2026'), findsOneWidget);
    expect(find.textContaining('Unfolded'), findsNothing);
    expect(find.text('View Recap'), findsNothing);
    expect(find.text('Watch Story'), findsNothing);

    final glow = tester.widget<UnfoldAmbientGlow>(find.byType(UnfoldAmbientGlow));
    expect(glow.style, UnfoldGlowStyle.iridescence);
    expect(glow.motionScale, greaterThan(1.0));

    await tester.tap(find.text('Oct 2026'));
    expect(watched, isTrue);

    await tester.tap(find.byIcon(Icons.close));
    expect(dismissed, isTrue);
  });

  testWidgets('UnfoldHomeBanner renders yearly Unfold without Watch Story button',
      (tester) async {
    final period = UnfoldPeriod.yearly(year: 2026);
    bool watched = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfoldHomeBanner(
            period: period,
            onWatch: () => watched = true,
            onDismiss: () {},
          ),
        ),
      ),
    );

    expect(find.text('2026'), findsOneWidget);
    expect(find.text('Watch Story'), findsNothing);
    await tester.tap(find.text('2026'));
    expect(watched, isTrue);
  });
}
