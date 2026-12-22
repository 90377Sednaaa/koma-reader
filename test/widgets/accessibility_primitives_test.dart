import 'package:material_ui/material_ui.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/app_top_bar.dart';
import 'package:koma/widgets/glass/glass.dart';
import 'package:koma/widgets/koma_toast.dart';
import 'package:koma/widgets/pressable.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _themed(Widget child) => MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(body: Center(child: child)),
    );

/// Looks for the Semantics widget directly - no SemanticsHandle lifecycle
/// to manage, and it verifies exactly the wiring the app controls.
Finder _labelled(String label) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == label,
    );

Finder _liveRegions() => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.liveRegion == true,
    );

void main() {
  testWidgets('PressableScale exposes a labelled button node', (tester) async {
    await tester.pumpWidget(_themed(PressableScale(
      semanticLabel: 'Open filters',
      onTap: () {},
      child: const SizedBox(width: 60, height: 60),
    )));

    final semantic = tester.widget<Semantics>(_labelled('Open filters'));
    expect(semantic.properties.button, isTrue);
    expect(semantic.container, isTrue);
  });

  testWidgets('GlassIconButton is labelled and at least 48dp', (tester) async {
    await tester.pumpWidget(_themed(GlassIconButton(
      icon: Icons.arrow_back_rounded,
      semanticLabel: 'Back',
      onTap: () {},
    )));

    expect(_labelled('Back'), findsOneWidget);
    final size = tester.getSize(find.byType(GlassIconButton));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('KomaGlassPill has a 48dp tap target and a label', (tester) async {
    await tester.pumpWidget(_themed(KomaGlassPill(
      label: 'All Formats',
      selected: false,
      onTap: () {},
    )));

    expect(_labelled('All Formats'), findsOneWidget);
    expect(
      tester.getSize(find.byType(KomaGlassPill)).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('toasts announce their message via a live region', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showKomaToast(
              context,
              message: 'Download failed',
              isError: true,
            ),
            child: const Text('Show'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));

    expect(find.text('Download failed'), findsOneWidget);
    expect(_liveRegions(), findsWidgets);

    // Drain the (longer) error toast timer so nothing is pending.
    await tester.pump(const Duration(seconds: 5));
  });
}
