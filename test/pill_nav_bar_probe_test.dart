import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glow_button.dart';
import 'package:koma/widgets/pill_nav_bar.dart';

/// UI probe for the floating pill nav bar.
///
/// These tests read back the painted decorations of [PillNavBar] and pin the
/// exact values that drive its visual weight, so any retuning of shadows,
/// translucency or borders is an explicit, reviewed change instead of drift.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  BoxDecoration shadowLayerOf(WidgetTester tester) {
    return tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((d) => d.decoration as BoxDecoration)
        .firstWhere((d) => d.boxShadow != null && d.boxShadow!.isNotEmpty);
  }

  BoxDecoration barSurfaceOf(WidgetTester tester) {
    return tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.gradient != null && d.border != null);
  }

  Future<void> pumpBar(WidgetTester tester, ThemeData theme) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          bottomNavigationBar: PillNavBar(index: 0, onSelect: _onSelect),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('pill nav bar shadow (elevation halo)', () {
    final themes = {
      'pureDark': AppTheme.pureDark,
      'light': AppTheme.light,
      'mattBlack': AppTheme.mattBlack,
    };
    themes.forEach((label, theme) {
      testWidgets('$label: two-layer soft halo', (tester) async {
        await pumpBar(tester, theme);
        final box = shadowLayerOf(tester);
        // TUNED: a tight contact layer plus a wide soft falloff replaces the
        // old single 45%-black slab. The pill floats instead of casting a
        // dark rim over the content scrolling behind it.
        final shadows = box.boxShadow!;
        expect(shadows, hasLength(2));
        expect(shadows[0].color, Colors.black.withValues(alpha: 0.26));
        expect(shadows[0].blurRadius, 12);
        expect(shadows[0].offset, const Offset(0, 5));
        expect(shadows[1].color, Colors.black.withValues(alpha: 0.14));
        expect(shadows[1].blurRadius, 28);
        expect(shadows[1].offset, const Offset(0, 10));
        expect(box.borderRadius, BorderRadius.circular(28));
      });
    });
  });

  group('pill nav bar surface (translucency + border)', () {
    testWidgets('pureDark: fill is opaque, border is a hairline',
        (tester) async {
      await pumpBar(tester, AppTheme.pureDark);
      final surface = barSurfaceOf(tester);

      // TUNED: with extendBody:true content scrolls behind the pill, so the
      // fill must be fully opaque -- no ghosting through the interior.
      final gradient = surface.gradient! as LinearGradient;
      final colors = gradient.colors;
      final palette = AppTheme.pureDarkPalette;
      expect(colors.first, palette.surface.withValues(alpha: 0.72));
      expect(colors.last, palette.surfaceHigh.withValues(alpha: 0.72));

      // The hairline stays as subtle edge definition against the backdrop.
      final side = (surface.border! as Border).top;
      expect(side.width, 1.0);
      expect(side.color, Colors.white.withValues(alpha: 0.12));

      expect(surface.borderRadius, BorderRadius.circular(28));
    });
  });

  group('glow button (brand CTA glow)', () {
    testWidgets('casts no drop shadow', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(
            body: Center(child: GlowButton(label: 'Go', onPressed: _tap)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ink = tester.widget<Ink>(find.byType(Ink));
      final deco = ink.decoration! as BoxDecoration;
      // REMOVED: the violet glow read like a misplaced drop shadow on dim
      // surfaces; the gradient alone carries the brand accent.
      expect(deco.boxShadow, isNull);
    });
  });
}

void _onSelect(int index) {}
void _tap() {}
