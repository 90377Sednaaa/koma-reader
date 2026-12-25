import 'package:material_ui/material_ui.dart';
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
      final derivedSecondary = customTheme.extension<KomaColors>()!.secondary;
      expect(derivedSecondary, isNotNull);
      expect(derivedSecondary, isNot(AppColors.secondary));
    });

    test('resolvePalette supports tintSurfaces and per-role custom overrides with AA text contrast', () {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance();
        final lb = b.computeLuminance();
        final hi = la > lb ? la : lb;
        final lo = la > lb ? lb : la;
        return (hi + 0.05) / (lo + 0.05);
      }

      for (final brightness in Brightness.values) {
        for (final pureBlack in [false, true]) {
          if (brightness == Brightness.light && pureBlack) continue;
          final tinted = AppTheme.resolvePalette(
            preset: AppThemePreset.emerald,
            brightness: brightness,
            pureBlack: pureBlack,
            tintSurfaces: true,
          );
          if (brightness == Brightness.dark && pureBlack) {
            expect(tinted.background, const Color(0xFF000000));
          } else {
            final base = brightness == Brightness.light
                ? AppTheme.lightPalette
                : AppTheme.pureDarkPalette;
            expect(tinted.background, isNot(base.background));
          }
          expect(contrast(tinted.textPrimary, tinted.surface), greaterThanOrEqualTo(4.5));
          expect(contrast(tinted.textMuted, tinted.surface), greaterThanOrEqualTo(4.5));
        }
      }

      final custom = AppTheme.resolvePalette(
        preset: AppThemePreset.custom,
        brightness: Brightness.dark,
        customPrimary: const Color(0xFF10B981),
        customSecondary: const Color(0xFFF59E0B),
        customSurface: const Color(0xFF1E2430),
        customBackground: const Color(0xFF11151C),
        tintSurfaces: true,
      );
      expect(custom.primary, const Color(0xFF10B981));
      expect(custom.secondary, const Color(0xFFF59E0B));
      expect(custom.surface, const Color(0xFF1E2430));
      expect(custom.background, const Color(0xFF11151C));
      expect(custom.surfaceHigh, isNot(custom.surface));
      expect(contrast(custom.textPrimary, custom.surface), greaterThanOrEqualTo(4.5));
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

  group('selected chip contrast', () {
    /// WCAG 2.x relative-contrast ratio for two opaque colours.
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    test('every preset keeps AA on a selected chip in both brightnesses', () {
      for (final brightness in Brightness.values) {
        for (final preset in AppThemePreset.values) {
          final theme = AppTheme.buildTheme(
            preset: preset,
            brightness: brightness,
            customPrimary: const Color(0xFF06B6D4),
          );
          final colors = theme.extension<KomaColors>()!;
          final chip = theme.chipTheme;
          // `ChoiceChip` resolves `chipTheme.secondarySelectedColor` for its
          // selected fill; `labelStyle` pins the label colour.
          final fill = chip.secondarySelectedColor;
          final label = chip.labelStyle?.color;
          expect(fill, isNotNull, reason: '${preset.name}/$brightness fill');
          expect(label, isNotNull, reason: '${preset.name}/$brightness label');
          final composited = Color.alphaBlend(fill!, colors.surface);
          expect(
            contrast(composited, label!),
            greaterThanOrEqualTo(4.5),
            reason: '${preset.name}/$brightness selected chip must stay '
                'readable (${composited.toARGB32().toRadixString(16)} on '
                '${label.toARGB32().toRadixString(16)})',
          );
        }
      }
    });

    test('a bright preset accent never fills a selected chip raw', () {
      final theme = AppTheme.buildTheme(
        preset: AppThemePreset.midnightDusk,
        brightness: Brightness.dark,
      );
      final chip = theme.chipTheme;
      // Regression: ColorScheme falls back `secondaryContainer` to
      // `secondary` (#FFD54F), so a null `secondarySelectedColor` painted the
      // chip bright yellow while the label stayed white (~1.4:1).
      expect(
        chip.secondarySelectedColor,
        isNot(AppThemePreset.midnightDusk.secondary),
      );
      expect(chip.secondarySelectedColor!.a, lessThan(1.0));
      // The checkmark has to read on the new translucent fill too.
      expect(chip.checkmarkColor, isNotNull);
      expect(
        contrast(
          Color.alphaBlend(
            chip.secondarySelectedColor!,
            theme.extension<KomaColors>()!.surface,
          ),
          chip.checkmarkColor!,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });
  });
}
