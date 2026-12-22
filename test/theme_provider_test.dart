import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/theme_provider.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults to system when nothing is stored', () async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeProvider();
    await theme.load();

    expect(theme.option, AppThemeOption.system);
    expect(theme.themeMode, ThemeMode.system);
  });

  test('stored option is restored on load', () async {
    SharedPreferences.setMockInitialValues({'app_theme': 'mattBlack'});
    final theme = ThemeProvider();
    await theme.load();

    expect(theme.option, AppThemeOption.mattBlack);
    expect(theme.themeMode, ThemeMode.dark);
  });

  test('unknown stored value falls back to system', () async {
    SharedPreferences.setMockInitialValues({'app_theme': 'neon'});
    final theme = ThemeProvider();
    await theme.load();

    expect(theme.option, AppThemeOption.system);
  });

  test('select persists and survives a new provider instance', () async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeProvider();
    await theme.load();

    var notifications = 0;
    theme.addListener(() => notifications++);
    await theme.select(AppThemeOption.mattBlack);

    expect(theme.option, AppThemeOption.mattBlack);
    expect(theme.themeMode, ThemeMode.dark);
    expect(notifications, 1);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ThemeProvider.themePreferenceKey), 'mattBlack');

    final reloaded = ThemeProvider();
    await reloaded.load();
    expect(reloaded.option, AppThemeOption.mattBlack);
  });

  test('themeMode mapping covers every option', () async {
    final expected = <AppThemeOption, ThemeMode>{
      AppThemeOption.system: ThemeMode.system,
      AppThemeOption.pureDark: ThemeMode.dark,
      AppThemeOption.light: ThemeMode.light,
      AppThemeOption.mattBlack: ThemeMode.dark,
    };
    for (final entry in expected.entries) {
      SharedPreferences.setMockInitialValues({
        'app_theme': entry.key.name,
      });
      final theme = ThemeProvider();
      await theme.load();

      expect(theme.option, entry.key);
      expect(theme.themeMode, entry.value);
    }
  });

  test('picker labels are the user-facing names', () {
    expect(AppThemeOption.pureDark.label, 'Dark');
    expect(AppThemeOption.mattBlack.label, 'Amoled Black');
    expect(AppThemeOption.system.label, 'System');
    expect(AppThemeOption.light.label, 'Light');
  });

  test('snackBarTheme defines high-contrast actionTextColor for all themes', () {
    expect(
      AppTheme.pureDark.snackBarTheme.actionTextColor,
      const Color(0xFFB388FF),
    );
    expect(
      AppTheme.mattBlack.snackBarTheme.actionTextColor,
      const Color(0xFFB388FF),
    );
    expect(
      AppTheme.light.snackBarTheme.actionTextColor,
      AppColors.primary,
    );
  });
}
