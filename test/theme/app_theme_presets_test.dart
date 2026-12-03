import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppThemePreset', () {
    test('defines 9 presets (8 curated + custom) with valid primary and secondary colors', () {
      expect(AppThemePreset.values.length, 9);
      for (final preset in AppThemePreset.values) {
        expect(preset.label.isNotEmpty, isTrue);
        expect(preset.primary, isNotNull);
        expect(preset.secondary, isNotNull);
      }
      final customTheme = AppTheme.buildTheme(
        preset: AppThemePreset.custom,
        brightness: Brightness.dark,
        customPrimary: const Color(0xFF06B6D4),
      );
      expect(customTheme.colorScheme.primary, const Color(0xFF06B6D4));
      expect(customTheme.extension<KomaColors>()!.secondary, AppColors.secondary);
    });

    test('buildTheme generates valid light and dark ThemeData with preset colors', () {
      final lightTheme = AppTheme.buildTheme(
        preset: AppThemePreset.nord,
        brightness: Brightness.light,
      );
      expect(lightTheme.brightness, Brightness.light);
      expect(lightTheme.colorScheme.primary, AppThemePreset.nord.primary);

      final darkTheme = AppTheme.buildTheme(
        preset: AppThemePreset.nord,
        brightness: Brightness.dark,
        pureBlack: false,
      );
      expect(darkTheme.brightness, Brightness.dark);
      expect(darkTheme.scaffoldBackgroundColor, const Color(0xFF0E0F13));

      final amoledTheme = AppTheme.buildTheme(
        preset: AppThemePreset.nord,
        brightness: Brightness.dark,
        pureBlack: true,
      );
      expect(amoledTheme.scaffoldBackgroundColor, const Color(0xFF000000));
    });

    test('KomaColors contains dynamic primary and secondary colors', () {
      final darkTheme = AppTheme.buildTheme(
        preset: AppThemePreset.sakura,
        brightness: Brightness.dark,
      );
      final colors = darkTheme.extension<KomaColors>()!;
      expect(colors.primary, AppThemePreset.sakura.primary);
      expect(colors.secondary, AppThemePreset.sakura.secondary);
    });

    test('buildTheme configures KomaSharedAxisPageTransitionsBuilder across platforms', () {
      final theme = AppTheme.buildTheme(
        preset: AppThemePreset.defaultViolet,
        brightness: Brightness.dark,
      );
      final transitions = theme.pageTransitionsTheme.builders;
      expect(transitions[TargetPlatform.android], isA<KomaSharedAxisPageTransitionsBuilder>());
      expect(transitions[TargetPlatform.iOS], isA<KomaSharedAxisPageTransitionsBuilder>());
      expect(transitions[TargetPlatform.windows], isA<KomaSharedAxisPageTransitionsBuilder>());
    });

    test('Constant Danger Rule: error & danger stay AppColors.danger across all presets', () {
      for (final preset in AppThemePreset.values) {
        final theme = AppTheme.buildTheme(
          preset: preset,
          brightness: Brightness.dark,
        );
        final colors = theme.extension<KomaColors>()!;
        expect(theme.colorScheme.error, AppColors.danger,
            reason: '${preset.name} colorScheme.error must stay constant danger');
        expect(colors.danger, AppColors.danger);
        final errBorder = theme.inputDecorationTheme.errorBorder as OutlineInputBorder;
        expect(errBorder.borderSide.color, AppColors.danger);
      }

      // Midnight Dusk yellow secondary gets dark ink foreground via onSecondary.
      final midnight = AppTheme.buildTheme(
        preset: AppThemePreset.midnightDusk,
        brightness: Brightness.dark,
      ).extension<KomaColors>()!;
      expect(midnight.secondary, const Color(0xFFFFD54F));
      expect(midnight.onSecondary, const Color(0xFF101216));
    });
  });
}
