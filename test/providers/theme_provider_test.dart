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
}
