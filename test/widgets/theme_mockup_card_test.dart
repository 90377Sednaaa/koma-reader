import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/appearance/widgets/theme_mockup_card.dart';
import 'package:koma/screens/appearance/widgets/theme_mode_selector.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('ThemeMockupCard renders phone bezel, badge when selected, and label', (tester) async {
    bool tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThemeMockupCard(
            preset: AppThemePreset.nord,
            isSelected: true,
            isDark: true,
            pureBlack: false,
            onTap: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Nord'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(find.byType(ThemeMockupCard));
    expect(tapped, isTrue);
  });

  testWidgets('ThemeMockupCard renders unselected state without check badge', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThemeMockupCard(
            preset: AppThemePreset.catppuccin,
            isSelected: false,
            isDark: false,
            pureBlack: false,
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Catppuccin'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  testWidgets('ThemeModeSelector renders 3 segments and calls callback on tap', (tester) async {
    ThemeModeOption? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThemeModeSelector(
            selectedMode: ThemeModeOption.dark,
            onModeSelected: (mode) => selected = mode,
          ),
        ),
      ),
    );

    expect(find.text('System'), findsOneWidget);
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);

    // Selected segment should show check icon
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(find.text('Light'));
    expect(selected, ThemeModeOption.light);
  });
}
