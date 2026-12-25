import 'package:material_ui/material_ui.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/cover_theme_service.dart';

/// Interactive vector phone preview mockup showcasing a theme preset.
class ThemeMockupCard extends StatelessWidget {
  const ThemeMockupCard({
    super.key,
    required this.preset,
    required this.isSelected,
    required this.isDark,
    required this.pureBlack,
    required this.onTap,
    this.primaryOverride,
    this.secondaryOverride,
    this.surfaceOverride,
    this.backgroundOverride,
    this.tintSurfaces = false,
    this.paletteStyle = CoverPaletteStyle.tonalSpot,
    this.showCustomizeIcon = false,
  });

  final AppThemePreset preset;
  final bool isSelected;
  final bool isDark;
  final bool pureBlack;
  final VoidCallback onTap;
  final Color? primaryOverride;
  final Color? secondaryOverride;
  final Color? surfaceOverride;
  final Color? backgroundOverride;
  final bool tintSurfaces;
  final CoverPaletteStyle paletteStyle;
  final bool showCustomizeIcon;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final resolved = AppTheme.resolvePalette(
      preset: preset,
      brightness: isDark ? Brightness.dark : Brightness.light,
      pureBlack: pureBlack,
      customPrimary: primaryOverride,
      customSecondary: secondaryOverride,
      customSurface: surfaceOverride,
      customBackground: backgroundOverride,
      tintSurfaces: tintSurfaces,
      paletteStyle: paletteStyle,
    );
    final primary = primaryOverride ?? resolved.primary;
    final secondary = secondaryOverride ?? resolved.secondary;
    final onPrimary = resolved.onPrimary;

    final Color canvasColor = resolved.background;
    final Color surfaceColor = resolved.surface;
    final Color surfaceHighColor = resolved.surfaceHigh;

    final Color borderColor = isSelected
        ? primary
        : (isDark ? const Color(0x2EFFFFFF) : AppTheme.lightHairline);

    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.only(right: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Phone Mockup Frame
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 96,
                height: 184,
                decoration: BoxDecoration(
                  color: canvasColor,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: borderColor,
                    width: isSelected ? 2.5 : 1.5,
                  ),
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                            color: primary.withValues(alpha: 0.25),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Mockup Top App Bar + Selection Badge
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 14,
                            decoration: BoxDecoration(
                              color: surfaceHighColor,
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                        ),
                        if (isSelected) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: primary,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Icon(
                                Icons.check,
                                size: 11,
                                color: onPrimary,
                              ),
                            ),
                          ),
                        ] else if (showCustomizeIcon) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.colorize_rounded,
                            size: 14,
                            color: colors.textMuted,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Mockup Content Card
                    Center(
                      child: Container(
                        width: 58,
                        height: 76,
                        decoration: BoxDecoration(
                          color: surfaceColor,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isDark
                                ? const Color(0x14FFFFFF)
                                : const Color(0x0F000000),
                            width: 1,
                          ),
                        ),
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Mini Toggle / Accent Pill
                            Container(
                              width: 28,
                              height: 13,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6.5),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Container(color: secondary),
                                  ),
                                  Expanded(
                                    child: Container(color: primary),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            Container(
                              height: 6,
                              width: 36,
                              decoration: BoxDecoration(
                                color: surfaceHighColor,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    // Mockup Bottom Navigation Bar
                    Container(
                      height: 16,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Container(
                              height: 10,
                              decoration: BoxDecoration(
                                color: surfaceHighColor,
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // Preset Label
              Text(
                preset.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? colors.textPrimary : colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
