import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('initializes with default settings', () async {
    final provider = ThemeProvider();
    await provider.load();

    expect(provider.mode, ThemeModeOption.system);
    expect(provider.preset, AppThemePreset.defaultViolet);
    expect(provider.pureBlack, isFalse);
    expect(provider.dateFormat, AppDateFormat.relative);
    expect(provider.komaExpressionsEnabled, isTrue);
    expect(provider.themeMode, ThemeMode.system);
  });

  test('migrates legacy app_theme = mattBlack correctly', () async {
    SharedPreferences.setMockInitialValues({
      ThemeProvider.legacyThemePreferenceKey: 'mattBlack',
    });

    final provider = ThemeProvider();
    await provider.load();

    expect(provider.mode, ThemeModeOption.dark);
    expect(provider.pureBlack, isTrue);
    expect(provider.themeMode, ThemeMode.dark);
  });

  test('migrates legacy app_theme = light correctly', () async {
    SharedPreferences.setMockInitialValues({
      ThemeProvider.legacyThemePreferenceKey: 'light',
    });

    final provider = ThemeProvider();
    await provider.load();

    expect(provider.mode, ThemeModeOption.light);
    expect(provider.pureBlack, isFalse);
    expect(provider.themeMode, ThemeMode.light);
  });

  test('updates and persists mode, preset, pureBlack, dateFormat, and expressions', () async {
    final provider = ThemeProvider();
    await provider.load();

    await provider.setMode(ThemeModeOption.dark);
    expect(provider.mode, ThemeModeOption.dark);
    expect(provider.themeMode, ThemeMode.dark);

    await provider.setPreset(AppThemePreset.catppuccin);
    expect(provider.preset, AppThemePreset.catppuccin);

    await provider.setPureBlack(true);
    expect(provider.pureBlack, isTrue);

    await provider.setDateFormat(AppDateFormat.iso);
    expect(provider.dateFormat, AppDateFormat.iso);

    await provider.setKomaExpressionsEnabled(false);
    expect(provider.komaExpressionsEnabled, isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_mode'), 'dark');
    expect(prefs.getString('theme_preset'), 'catppuccin');
    expect(prefs.getBool('pure_black_dark_mode'), isTrue);
    expect(prefs.getString('date_format'), 'iso');
    expect(prefs.getBool('koma_expressions_enabled'), isFalse);

    final reloaded = ThemeProvider();
    await reloaded.load();
    expect(reloaded.komaExpressionsEnabled, isFalse);
  });

  test('persists font size, surface tint, and per-role custom theme overrides', () async {
    final provider = ThemeProvider();
    await provider.load();

    expect(provider.fontSize, AppFontSize.system);
    expect(provider.tintSurfaces, isFalse);

    await provider.setFontSize(AppFontSize.large);
    await provider.setTintSurfaces(true);
    await provider.setCustomTheme(
      primary: const Color(0xFF10B981),
      secondary: const Color(0xFFF59E0B),
      surface: const Color(0xFF1E2430),
      background: const Color(0xFF11151C),
      tintSurfaces: true,
    );

    final reloaded = ThemeProvider();
    await reloaded.load();
    expect(reloaded.fontSize, AppFontSize.large);
    expect(reloaded.fontSize.scaleFactor, 1.15);
    expect(reloaded.tintSurfaces, isTrue);
    expect(reloaded.preset, AppThemePreset.custom);
    expect(reloaded.customPrimary, const Color(0xFF10B981));
    expect(reloaded.customSecondary, const Color(0xFFF59E0B));
    expect(reloaded.customSurface, const Color(0xFF1E2430));
    expect(reloaded.customBackground, const Color(0xFF11151C));
    expect(reloaded.hasCustomElementOverrides, isTrue);

    // Clearing optional overrides back to Auto persists cleanly.
    await reloaded.setCustomTheme(
      primary: const Color(0xFF10B981),
      secondary: null,
      surface: null,
      background: null,
    );
    final cleared = ThemeProvider();
    await cleared.load();
    expect(cleared.customSecondary, isNull);
    expect(cleared.customSurface, isNull);
    expect(cleared.customBackground, isNull);
    expect(cleared.hasCustomElementOverrides, isFalse);
  });

  test('maintains backwards compatibility for option getter', () async {
    final provider = ThemeProvider();
    await provider.load();

    await provider.setMode(ThemeModeOption.light);
    expect(provider.option, AppThemeOption.light);

    await provider.setMode(ThemeModeOption.dark);
    await provider.setPureBlack(false);
    expect(provider.option, AppThemeOption.pureDark);

    await provider.setPureBlack(true);
    expect(provider.option, AppThemeOption.mattBlack);
  });

  group('legacy ThemeProvider option & snackBarTheme', () {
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

    test('snackBarTheme defines high-contrast actionTextColor for all themes',
        () {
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
  });
}
