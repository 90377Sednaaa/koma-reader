import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Koma dark theme carries the brand tokens', () {
    final theme = AppTheme.pureDark;
    expect(theme.scaffoldBackgroundColor, const Color(0xFF0E0F13));
    expect(theme.colorScheme.primary, AppColors.primary);
  });

  test('the bundled Poppins family drives the text theme', () {
    // Poppins ships in assets/fonts. A theme style that falls back to the
    // platform face means the family declaration or pubspec font block broke.
    for (final theme in [
      AppTheme.pureDark,
      AppTheme.light,
      AppTheme.mattBlack,
    ]) {
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Poppins');
      expect(theme.textTheme.titleLarge?.fontFamily, 'Poppins');
    }
  });

  test('every theme exposes its KomaColors palette', () {
    for (final theme in [AppTheme.pureDark, AppTheme.light, AppTheme.mattBlack]) {
      final colors = theme.extension<KomaColors>();
      expect(colors, isNotNull);
      // The scaffold is painted from the palette itself.
      expect(theme.scaffoldBackgroundColor, colors!.background);
    }
  });

  test('pureDark matches the legacy dark hexes', () {
    final colors = AppTheme.pureDark.extension<KomaColors>()!;
    expect(colors.background, const Color(0xFF0E0F13));
    expect(colors.surface, const Color(0xFF1A1C23));
    expect(colors.surfaceHigh, const Color(0xFF252833));
    expect(colors.textPrimary, const Color(0xFFFFFFFF));
    expect(colors.textMuted, const Color(0xFF9AA0A6));
    expect(AppTheme.mattBlack.extension<KomaColors>()!.textMuted,
        colors.textMuted);
  });

  test('the three palettes are visually distinct', () {
    final pure = AppTheme.pureDark.extension<KomaColors>()!;
    final light = AppTheme.light.extension<KomaColors>()!;
    final matt = AppTheme.mattBlack.extension<KomaColors>()!;

    expect(pure.background, isNot(light.background));
    expect(pure.background, isNot(matt.background));
    expect(light.background, isNot(matt.background));

    expect(matt.background, Colors.black);
    expect(matt.surface, const Color(0xFF0A0A0C));
    expect(matt.surfaceHigh, const Color(0xFF141417));

    expect(light.background, const Color(0xFFF6F7FB));
    expect(light.surface, Colors.white);
    expect(light.textPrimary, const Color(0xFF14161C));
    expect(light.textMuted, const Color(0xFF5F6673));
  });

  testWidgets('context.komaColors resolves from the ambient theme',
      (tester) async {
    KomaColors? captured;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) {
            captured = context.komaColors;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(captured, AppTheme.lightPalette);
  });

  test('KomaColors equality and lerp behave', () {
    const a = KomaColors(
      background: Color(0xFF000000),
      surface: Color(0xFF000000),
      surfaceHigh: Color(0xFF000000),
      textPrimary: Color(0xFFFFFFFF),
      textMuted: Color(0xFF888888),
    );
    expect(a, a.copyWith());
    expect(a.hashCode, a.copyWith().hashCode);
    expect(a == a.copyWith(background: const Color(0xFF111111)), isFalse);

    final half = a.lerp(AppTheme.lightPalette, 0.5);
    expect(half.background, Color.lerp(const Color(0xFF000000),
        const Color(0xFFF6F7FB), 0.5));
    // Lerp without an operand keeps the receiver.
    expect(identical(a.lerp(null, 0.5), a), isTrue);
  });

  test('every theme preset wires colorScheme.onPrimary and white active switch thumbs', () {
    for (final preset in AppThemePreset.values) {
      for (final config in const [
        (brightness: Brightness.dark, pureBlack: false),
        (brightness: Brightness.dark, pureBlack: true),
        (brightness: Brightness.light, pureBlack: false),
      ]) {
        final theme = AppTheme.buildTheme(
          preset: preset,
          brightness: config.brightness,
          pureBlack: config.pureBlack,
        );
        final colors = theme.extension<KomaColors>()!;
        expect(
          theme.colorScheme.onPrimary,
          colors.onPrimary,
          reason: '$preset (${config.brightness}, pureBlack=${config.pureBlack})',
        );
        expect(
          theme.switchTheme.thumbColor?.resolve({WidgetState.selected}),
          Colors.white,
          reason: 'Active toggle thumb circle must be white for $preset',
        );
        expect(
          theme.switchTheme.trackColor?.resolve({WidgetState.selected}),
          colors.primary,
          reason: 'Active toggle track must use primary accent for $preset',
        );
        expect(
          theme.switchTheme.trackOutlineColor?.resolve({WidgetState.selected}),
          Colors.transparent,
          reason: 'Active toggle track outline must be transparent for $preset',
        );
      }
    }
  });
}
