import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/koma_nav_icon.dart';
import 'package:koma/widgets/pill_nav_bar.dart';

void main() {
  testWidgets('PillNavBar uses dynamic primary color from AppThemePreset', (tester) async {
    final themeData = AppTheme.buildTheme(
      preset: AppThemePreset.nord,
      brightness: Brightness.dark,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: themeData,
        home: Scaffold(
          bottomNavigationBar: PillNavBar(
            index: 0,
            onSelect: (_) {},
          ),
        ),
      ),
    );

    // Initial item at index 0 should be selected with KomaNavIconKind.home
    final activeIconFinder = find.byWidgetPredicate(
      (w) => w is KomaNavIcon && w.kind == KomaNavIconKind.home && w.selected,
    );
    expect(activeIconFinder, findsOneWidget);

    final activeIcon = tester.widget<KomaNavIcon>(activeIconFinder);
    expect(activeIcon.color, equals(AppThemePreset.nord.primary));

    // Active label text style should also use preset primary
    final activeTextFinder = find.text('Home');
    expect(activeTextFinder, findsOneWidget);
    final activeText = tester.widget<AnimatedDefaultTextStyle>(
      find.ancestor(of: activeTextFinder, matching: find.byType(AnimatedDefaultTextStyle)).first,
    );
    expect(activeText.style.color, equals(AppThemePreset.nord.primary));
  });

  testWidgets('PillNavBar updates active color when preset changes to Sakura', (tester) async {
    final sakuraTheme = AppTheme.buildTheme(
      preset: AppThemePreset.sakura,
      brightness: Brightness.dark,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: sakuraTheme,
        home: Scaffold(
          bottomNavigationBar: PillNavBar(
            index: 1,
            onSelect: (_) {},
          ),
        ),
      ),
    );

    final activeIconFinder = find.byWidgetPredicate(
      (w) =>
          w is KomaNavIcon && w.kind == KomaNavIconKind.library && w.selected,
    );
    expect(activeIconFinder, findsOneWidget);

    final activeIcon = tester.widget<KomaNavIcon>(activeIconFinder);
    expect(activeIcon.color, equals(AppThemePreset.sakura.primary));
  });
}
