import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/screens/appearance/appearance_screen.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('AppearanceScreen renders Theme section, mockups, Pure black switch, and Date format', (tester) async {
    final themeProvider = ThemeProvider();
    await themeProvider.load();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: themeProvider,
        child: const MaterialApp(
          home: AppearanceScreen(),
        ),
      ),
    );

    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Pure black dark mode'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);
    expect(find.text('Date format'), findsOneWidget);

    // Tapping Pure black dark mode switch toggles state
    await tester.ensureVisible(find.text('Pure black dark mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pure black dark mode'));
    await tester.pumpAndSettle();
    expect(themeProvider.pureBlack, isTrue);

    // Tapping a preset in the carousel updates the preset
    await tester.ensureVisible(find.text('Nord'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nord'));
    await tester.pumpAndSettle();
    expect(themeProvider.preset, AppThemePreset.nord);

    // Koma expressions switch hides expression artwork and persists.
    expect(find.text('Koma expressions'), findsOneWidget);
    await tester.ensureVisible(find.text('Koma expressions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Koma expressions'));
    await tester.pumpAndSettle();
    expect(themeProvider.komaExpressionsEnabled, isFalse);

    // Tapping Date format opens the modal bottom sheet
    await tester.ensureVisible(find.text('Date format'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Date format'));
    await tester.pumpAndSettle();

    // 2 widgets: 1 on screen subtitle, 1 in the sheet title
    expect(find.text('Relative (e.g. 2 hours ago)'), findsNWidgets(2));
    expect(find.widgetWithText(ListTile, 'Default (M/d/yy)'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'ISO 8601 (yyyy-MM-dd)'), findsOneWidget);

    // Select ISO 8601
    await tester.tap(find.widgetWithText(ListTile, 'ISO 8601 (yyyy-MM-dd)'));
    await tester.pumpAndSettle();

    expect(themeProvider.dateFormat, AppDateFormat.iso);
  });

  testWidgets('AppearanceScreen custom color picker applies and persists custom accent',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final themeProvider = ThemeProvider();
    await themeProvider.load();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: themeProvider,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const AppearanceScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('appearance_custom_color_tile')));
    await tester.pumpAndSettle();

    expect(find.text('Live accent preview'), findsOneWidget);
    final hexField = find.byKey(const Key('custom_color_hex_field'));
    await tester.enterText(hexField, '#10B981');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('custom_color_apply_button')));
    await tester.pumpAndSettle();

    expect(themeProvider.preset, AppThemePreset.custom);
    expect(themeProvider.customPrimary, const Color(0xFF10B981));
    expect(themeProvider.activePrimary, const Color(0xFF10B981));
    expect(find.text('Active • #10B981'), findsOneWidget);

    // Reload ThemeProvider from SharedPreferences to verify persistence
    final reloaded = ThemeProvider();
    await reloaded.load();
    expect(reloaded.preset, AppThemePreset.custom);
    expect(reloaded.customPrimary, const Color(0xFF10B981));
  });

  testWidgets('AppearanceScreen font size selector and tint surfaces toggle update ThemeProvider',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final themeProvider = ThemeProvider();
    await themeProvider.load();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: themeProvider,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const AppearanceScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('appearance_font_size_card')), findsOneWidget);
    expect(find.text('Small'), findsOneWidget);
    expect(find.text('Medium'), findsOneWidget);
    expect(find.text('Large'), findsOneWidget);

    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();
    expect(themeProvider.fontSize, AppFontSize.large);

    await tester.tap(find.byKey(const Key('appearance_tint_surfaces_switch')));
    await tester.pumpAndSettle();
    expect(themeProvider.tintSurfaces, isTrue);

    // Custom Theme opens as a full page with collapsible Advanced settings, role switching, and reset.
    await tester.tap(find.byKey(const Key('appearance_custom_color_tile')));
    await tester.pumpAndSettle();
    expect(find.text('Advanced settings'), findsOneWidget);
    expect(find.text('Secondary'), findsNothing);
    final advToggle = find.byKey(const Key('custom_color_advanced_toggle'));
    await tester.ensureVisible(advToggle);
    await tester.tap(advToggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Secondary'));
    await tester.pumpAndSettle();
    expect(find.text('Secondary: auto from accent'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('custom_color_hex_field')),
      '#F59E0B',
    );
    await tester.pumpAndSettle();
    expect(find.text('Secondary: custom override'), findsOneWidget);
    await tester.tap(find.byKey(const Key('custom_color_reset_role_button')));
    await tester.pumpAndSettle();
    expect(find.text('Secondary: auto from accent'), findsOneWidget);

    // Color Harmony chips must keep a constant width when selected (no
    // checkmark expansion / wrap jump) and update auto Secondary live.
    final tonalChip = find.byKey(const Key('custom_color_harmony_tonalSpot'));
    final vibrantChip = find.byKey(const Key('custom_color_harmony_vibrant'));
    final monoChip = find.byKey(const Key('custom_color_harmony_monochrome'));
    await tester.ensureVisible(monoChip);
    await tester.pumpAndSettle();

    final tonalWidthBefore = tester.getSize(tonalChip).width;
    final vibrantWidthBefore = tester.getSize(vibrantChip).width;
    final monoWidthBefore = tester.getSize(monoChip).width;

    final hexBefore = tester
        .widget<TextField>(find.byKey(const Key('custom_color_hex_field')))
        .controller!
        .text;

    await tester.tap(monoChip);
    await tester.pumpAndSettle();

    expect(tester.getSize(tonalChip).width, tonalWidthBefore);
    expect(tester.getSize(vibrantChip).width, vibrantWidthBefore);
    expect(tester.getSize(monoChip).width, monoWidthBefore);

    final hexAfter = tester
        .widget<TextField>(find.byKey(const Key('custom_color_hex_field')))
        .controller!
        .text;
    expect(hexAfter, isNot(hexBefore));
  });
}
