import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/koma_typography.dart';

void main() {
  const roles = <String, TextStyle>{
    'eyebrow': KomaText.eyebrow,
    'badge': KomaText.badge,
    'meta': KomaText.meta,
    'label': KomaText.label,
    'bodySmall': KomaText.bodySmall,
    'bodySmallStrong': KomaText.bodySmallStrong,
    'body': KomaText.body,
    'bodyStrong': KomaText.bodyStrong,
    'field': KomaText.field,
    'button': KomaText.button,
    'subtitle': KomaText.subtitle,
    'title': KomaText.title,
    'headline': KomaText.headline,
    'display': KomaText.display,
  };

  test('the type scale has nine rungs and one family', () {
    expect(
      roles.values.map((style) => style.fontSize).toSet(),
      equals(<double>{10, 11, 12, 13, 14, 16, 18, 22, 26}),
    );
    for (final entry in roles.entries) {
      expect(entry.value.fontFamily, kKomaFontFamily, reason: entry.key);
    }
  });

  test('themed roles carry the right ink', () {
    final colors = AppTheme.lightPalette;
    final styles = KomaTextStyles(colors);

    for (final muted in [
      styles.eyebrow,
      styles.meta,
      styles.bodySmall,
    ]) {
      expect(muted.color, colors.textMuted);
    }
    for (final primary in [
      styles.label,
      styles.bodySmallStrong,
      styles.body,
      styles.bodyStrong,
      styles.field,
      styles.subtitle,
      styles.title,
      styles.headline,
      styles.display,
    ]) {
      expect(primary.color, colors.textPrimary);
    }
    expect(styles.button.color, colors.onPrimary);
    expect(styles.badge.color, isNull);
  });

  test('the Material text theme maps onto the same roles', () {
    final colors = AppTheme.lightPalette;
    final theme =
        buildKomaTextTheme(Typography.material2021().black, colors);

    expect(theme.titleLarge, KomaText.title.copyWith(color: colors.textPrimary));
    expect(theme.titleMedium,
        KomaText.subtitle.copyWith(color: colors.textPrimary));
    expect(theme.bodyLarge, KomaText.body.copyWith(color: colors.textPrimary));
    // The larger body rung is primary copy; the smaller one is secondary.
    expect(theme.bodyMedium, KomaText.bodySmall.copyWith(color: colors.textMuted));
    expect(theme.bodySmall, KomaText.meta.copyWith(color: colors.textMuted));
    expect(theme.labelLarge, KomaText.button.copyWith(color: colors.textPrimary));
  });

  testWidgets('context.komaText follows the ambient palette', (tester) async {
    KomaTextStyles? styles;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Builder(
          builder: (context) {
            styles = context.komaText;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(styles!.colors, AppTheme.pureDarkPalette);
    expect(styles!.title.color, AppTheme.pureDarkPalette.textPrimary);
    expect(styles, KomaTextStyles(AppTheme.pureDarkPalette));
  });
}
