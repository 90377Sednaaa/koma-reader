import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../models/appearance_settings.dart';
import '../../../providers/theme_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../appearance/widgets/custom_color_picker_sheet.dart';
import '../../appearance/widgets/theme_mockup_card.dart';
import '../../appearance/widgets/theme_mode_selector.dart';

/// Step 2: Live appearance personalization reusing Koma's theme mode selector,
/// vector phone preset carousel, Custom Theme page, and AMOLED toggle.
class OnboardingAppearanceStep extends StatelessWidget {
  const OnboardingAppearanceStep({super.key});

  Future<void> _openCustomTheme(
    BuildContext context,
    ThemeProvider theme,
  ) async {
    final picked = await showCustomColorPickerSheet(
      context,
      initialColor: theme.activePrimary,
      initialSecondary:
          theme.preset == AppThemePreset.custom ? theme.customSecondary : null,
      initialSurface:
          theme.preset == AppThemePreset.custom ? theme.customSurface : null,
      initialBackground:
          theme.preset == AppThemePreset.custom ? theme.customBackground : null,
      initialTintSurfaces: theme.tintSurfaces,
      initialPaletteStyle: theme.customPaletteStyle,
    );
    if (picked != null) {
      await theme.setCustomTheme(
        primary: picked.primary,
        secondary: picked.secondary,
        surface: picked.surface,
        background: picked.background,
        tintSurfaces: picked.tintSurfaces,
        paletteStyle: picked.paletteStyle,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final theme = context.watch<ThemeProvider>();
    final isSystemDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final isDark = theme.mode == ThemeModeOption.system
        ? isSystemDark
        : theme.mode == ThemeModeOption.dark;
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Make it yours',
            style: context.komaText.display.copyWith(
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Pick a theme mode and color palette. You can fine-tune everything anytime in Appearance.',
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 22),
          ThemeModeSelector(
            selectedMode: theme.mode,
            onModeSelected: (mode) => theme.setMode(mode),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 224,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: AppThemePreset.values.length,
              itemBuilder: (context, index) {
                final preset = AppThemePreset.values[index];
                final isSelected = preset == theme.preset;
                final isCustom = preset == AppThemePreset.custom;
                return KeyedSubtree(
                  key: Key('onboarding_theme_${preset.name}'),
                  child: ThemeMockupCard(
                    preset: preset,
                    isSelected: isSelected,
                    isDark: isDark,
                    pureBlack: theme.pureBlack,
                    primaryOverride: isCustom ? theme.customPrimary : null,
                    secondaryOverride: isCustom ? theme.customSecondary : null,
                    surfaceOverride: isCustom ? theme.customSurface : null,
                    backgroundOverride:
                        isCustom ? theme.customBackground : null,
                    tintSurfaces: theme.tintSurfaces,
                    paletteStyle: theme.customPaletteStyle,
                    showCustomizeIcon: isCustom,
                    onTap: () {
                      if (isCustom) {
                        _openCustomTheme(context, theme);
                      } else {
                        theme.setPreset(preset);
                      }
                    },
                  ),
                );
              },
            ),
          ),
          if (isDark) ...[
            const SizedBox(height: 14),
            Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                key: const Key('onboarding_pure_black_switch'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                title: Text(
                  'Pure black dark mode',
                  style: context.komaText.bodyStrong,
                ),
                subtitle: Text(
                  'True #000000 canvas for OLED screens',
                  style: context.komaText.meta.copyWith(color: colors.textMuted),
                ),
                value: theme.pureBlack,
                onChanged: (v) => theme.setPureBlack(v),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
