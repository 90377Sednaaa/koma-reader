import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/appearance/widgets/custom_color_picker_sheet.dart';
import 'package:koma/screens/appearance/widgets/theme_mockup_card.dart';
import 'package:koma/screens/appearance/widgets/theme_mode_selector.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/cover_theme_service.dart';
import 'package:koma/theme/koma_typography.dart';
import 'package:koma/widgets/app_top_bar.dart';
import 'package:koma/widgets/glass/koma_frosted_top_bar.dart';
import 'package:koma/widgets/glass/koma_glass_card.dart';
import 'package:koma/widgets/glass/koma_glass_sheet.dart';
import 'package:koma/widgets/glass/koma_segmented_control.dart';

/// Full Mihon-style Appearance settings screen featuring segmented theme
/// mode controls, interactive vector phone preview mockups, AMOLED dark
/// mode toggle, and customizable display date formatting.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final theme = context.watch<ThemeProvider>();
    final isSystemDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final isDark = theme.mode == ThemeModeOption.system
        ? isSystemDark
        : theme.mode == ThemeModeOption.dark;

    return RepaintBoundary(
      child: Scaffold(
        backgroundColor: colors.background,
        body: KomaFrostedPageLayout(
          topBar: const AppTopBar(title: 'Appearance', plainBack: true),
          bodyBuilder: (context, topInset) => SingleChildScrollView(
            clipBehavior: Clip.none,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              20,
              topInset + 10,
              20,
              MediaQuery.paddingOf(context).bottom + 16,
            ),
            child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Theme Section Header
                    _SectionHeader(title: 'Theme', color: colors.primary),
                    const SizedBox(height: 12),
                    // Tri-State Mode Selector: [ System | Light | Dark ]
                    ThemeModeSelector(
                      selectedMode: theme.mode,
                      onModeSelected: (mode) => theme.setMode(mode),
                    ),
                    const SizedBox(height: 18),
                    // Theme Presets Carousel (including Custom accent card)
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
                          return ThemeMockupCard(
                            preset: preset,
                            isSelected: isSelected,
                            isDark: isDark,
                            pureBlack: theme.pureBlack,
                            primaryOverride:
                                isCustom ? theme.customPrimary : null,
                            secondaryOverride:
                                isCustom ? theme.customSecondary : null,
                            surfaceOverride:
                                isCustom ? theme.customSurface : null,
                            backgroundOverride:
                                isCustom ? theme.customBackground : null,
                            tintSurfaces: theme.tintSurfaces,
                            paletteStyle: theme.customPaletteStyle,
                            showCustomizeIcon: isCustom,
                            onTap: () {
                              if (isCustom) {
                                _openCustomColorPicker(context, theme);
                              } else {
                                theme.setPreset(preset);
                              }
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Custom Accent Color Picker Row
                    KomaGlassCard(
                      child: ListTile(
                        key: const Key('appearance_custom_color_tile'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        leading: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: theme.activePrimary,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: context.komaHairline(
                                const Color(0x33FFFFFF),
                              ),
                              width: 1.2,
                            ),
                          ),
                        ),
                        title: Text(
                          'Custom accent color',
                          style: context.komaText.bodyStrong,
                        ),
                        subtitle: Text(
                          theme.preset == AppThemePreset.custom
                              ? (theme.hasCustomElementOverrides
                                  ? 'Active • ${formatHexColor(theme.customPrimary)} • Custom palette'
                                  : 'Active • ${formatHexColor(theme.customPrimary)}')
                              : 'Customize accent, secondary, surface & canvas',
                          style: context.komaText.bodySmall,
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: colors.textMuted,
                        ),
                        onTap: () => _openCustomColorPicker(context, theme),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Pure Black Dark Mode (AMOLED) & Tint UI Surfaces
                    KomaGlassCard(
                      child: Column(
                        children: [
                          SwitchListTile(
                            key: const Key('appearance_tint_surfaces_switch'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 2,
                            ),
                            title: Text(
                              'Tint UI surfaces',
                              style: context.komaText.bodyStrong,
                            ),
                            subtitle: Text(
                              'Subtly tint cards, sheets, and canvas with your accent',
                              style: context.komaText.bodySmall,
                            ),
                            value: theme.tintSurfaces,
                            onChanged: (val) => theme.setTintSurfaces(val),
                          ),
                          Divider(
                            height: 1,
                            color: context.komaHairline(
                              Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          SwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 2,
                            ),
                            title: Text(
                              'Pure black dark mode',
                              style: context.komaText.bodyStrong,
                            ),
                            subtitle: Text(
                              'Use pitch black colors in dark mode (AMOLED)',
                              style: context.komaText.bodySmall,
                            ),
                            value: theme.pureBlack,
                            onChanged: (val) => theme.setPureBlack(val),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    KomaGlassCard(
                      child: Column(
                        children: [
                          SwitchListTile(
                            key: const ValueKey('appearance_dynamic_cover_switch'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 2,
                            ),
                            title: Text(
                              'Dynamic cover theme',
                              style: context.komaText.bodyStrong,
                            ),
                            subtitle: Text(
                              'Tint manga details & reader from cover art',
                              style: context.komaText.bodySmall,
                            ),
                            value: theme.dynamicCoverTheme,
                            onChanged: (val) => theme.setDynamicCoverTheme(val),
                          ),
                          if (theme.dynamicCoverTheme) ...[
                            Divider(
                              height: 1,
                              color: context.komaHairline(
                                Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            ListTile(
                              key: const ValueKey('appearance_palette_style_tile'),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              title: Text(
                                'Cover palette style',
                                style: context.komaText.bodyStrong,
                              ),
                              subtitle: Text(
                                theme.coverPaletteStyle.label,
                                style: context.komaText.bodySmall,
                              ),
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: colors.textMuted,
                              ),
                              onTap: () => _showPaletteStyleSheet(context, theme),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 26),
                    // Display Section Header
                    _SectionHeader(title: 'Display', color: colors.primary),
                    const SizedBox(height: 12),
                    // App-wide Font Size Selector
                    KomaGlassCard(
                      key: const Key('appearance_font_size_card'),
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Font size',
                                  style: context.komaText.bodyStrong,
                                ),
                              ),
                              Text(
                                theme.fontSize.label,
                                style: context.komaText.label.copyWith(
                                  color: colors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          KomaSegmentedControl<AppFontSize>(
                            key: const Key('appearance_font_size_control'),
                            value: theme.fontSize,
                            height: 44,
                            showCheckmark: false,
                            onChanged: (size) => theme.setFontSize(size),
                            segments: [
                              for (final size in AppFontSize.values)
                                KomaSegment(value: size, label: size.label),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Chapter 12 • Preview text scales across Koma',
                            style: context.komaText.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Date Format Picker Tile
                    KomaGlassCard(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        title: Text(
                          'Date format',
                          style: context.komaText.bodyStrong,
                        ),
                        subtitle: Text(
                          theme.dateFormat.label,
                          style: context.komaText.bodySmall,
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: colors.textMuted,
                        ),
                        onTap: () => _showDateFormatSheet(context, theme),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Koma expression artwork (loading, chapter, and edge art)
                    KomaGlassCard(
                      child: SwitchListTile(
                        key: const Key('appearance_koma_expressions_toggle'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 2,
                        ),
                        title: Text(
                          'Koma expressions',
                          style: context.komaText.bodyStrong,
                        ),
                        subtitle: Text(
                          "Show Koma's expression art across the app",
                          style: context.komaText.bodySmall,
                        ),
                        value: theme.komaExpressionsEnabled,
                        onChanged: (val) =>
                            theme.setKomaExpressionsEnabled(val),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
          ),
        ),
      ),
    );
  }

  Future<void> _openCustomColorPicker(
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

  void _showPaletteStyleSheet(BuildContext context, ThemeProvider theme) {
    showKomaGlassSheet<void>(
      context: context,
      title: 'Cover palette style',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final style in CoverPaletteStyle.values)
            ListTile(
              title: Text(
                style.label,
                style: sheetContext.komaText.bodyStrong,
              ),
              trailing: theme.coverPaletteStyle == style
                  ? Icon(Icons.check_rounded, color: theme.activePrimary)
                  : null,
              onTap: () async {
                final nav = Navigator.of(sheetContext);
                await theme.setCoverPaletteStyle(style);
                if (nav.mounted) nav.pop();
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  void _showDateFormatSheet(BuildContext context, ThemeProvider theme) {
    final now = DateTime.now();

    showKomaGlassSheet<void>(
      context: context,
      title: 'Date format',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final format in AppDateFormat.values)
            ListTile(
              title: Text(
                format.label,
                style: sheetContext.komaText.bodyStrong,
              ),
              subtitle: Text(
                'Preview: ${AppDateFormatter.format(now.subtract(const Duration(hours: 3)), format, now: now)}',
                style: sheetContext.komaText.bodySmall,
              ),
              trailing: theme.dateFormat == format
                  ? Icon(Icons.check_rounded, color: theme.activePrimary)
                  : null,
              onTap: () async {
                final nav = Navigator.of(sheetContext);
                await theme.setDateFormat(format);
                if (nav.mounted) nav.pop();
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 2),
      child: Text(
        title,
        style: KomaText.label.copyWith(
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
