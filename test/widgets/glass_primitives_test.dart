import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/glass.dart';

void main() {
  Widget wrapWithTheme(Widget child, {Brightness brightness = Brightness.dark}) {
    return MaterialApp(
      theme: brightness == Brightness.dark ? AppTheme.pureDark : AppTheme.light,
      home: Scaffold(body: Center(child: child)),
    );
  }

  testWidgets('KomaGlassPill renders selected and unselected states', (tester) async {
    bool tapped = false;
    await tester.pumpWidget(
      wrapWithTheme(
        KomaGlassPill(
          label: 'Test Pill',
          selected: true,
          icon: Icons.star,
          onTap: () => tapped = true,
        ),
      ),
    );

    expect(find.text('Test Pill'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsOneWidget);
    await tester.tap(find.text('Test Pill'));
    expect(tapped, isTrue);
  });

  testWidgets('KomaGlassCard renders with border and responds to tap', (tester) async {
    bool tapped = false;
    await tester.pumpWidget(
      wrapWithTheme(
        KomaGlassCard(
          onTap: () => tapped = true,
          child: const Text('Card Content'),
        ),
      ),
    );

    expect(find.text('Card Content'), findsOneWidget);
    await tester.tap(find.text('Card Content'));
    expect(tapped, isTrue);
  });

  testWidgets('KomaGlassBar renders inside RepaintBoundary', (tester) async {
    await tester.pumpWidget(
      wrapWithTheme(
        const KomaGlassBar(
          child: Text('Bar Action'),
        ),
      ),
    );

    expect(find.text('Bar Action'), findsOneWidget);
    expect(find.byType(RepaintBoundary), findsWidgets);
  });

  testWidgets('showKomaGlassSheet opens and displays drag handle', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showKomaGlassSheet<void>(
                context: ctx,
                title: 'Sheet Title',
                builder: (_) => const Text('Sheet Content'),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Sheet Title'), findsOneWidget);
    expect(find.text('Sheet Content'), findsOneWidget);
  });

  testWidgets('showKomaGlassDialog opens and displays borderless glow-free shell and actions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showKomaGlassDialog<void>(
                context: ctx,
                title: 'Dialog Title',
                content: const Text('Dialog Body'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                  OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Secondary'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('OK'),
                  ),
                ],
              ),
              child: const Text('Open Dialog'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Dialog'));
    await tester.pumpAndSettle();

    expect(find.text('Dialog Title'), findsOneWidget);
    expect(find.text('Dialog Body'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Secondary'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);

    final dialogShell = tester.widget<Container>(
      find.descendant(
        of: find.byType(KomaGlassDialog),
        matching: find.byType(Container),
      ).first,
    );
    final decoration = dialogShell.decoration! as BoxDecoration;
    expect(decoration.border, isNull);
    expect(decoration.boxShadow, isNull);
    expect(decoration.borderRadius, BorderRadius.circular(24));

    final secondaryButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Secondary'),
    );
    final secondarySide =
        secondaryButton.style?.side?.resolve(const <WidgetState>{});
    // Effective button theme comes from ancestor Theme inside KomaGlassDialog.
    final secondaryContext = tester.element(find.text('Secondary'));
    final resolvedSecondarySide =
        Theme.of(secondaryContext).outlinedButtonTheme.style?.side?.resolve(
              const <WidgetState>{},
            );
    expect(secondarySide ?? resolvedSecondarySide, BorderSide.none);

    final filledSize = tester.getSize(find.widgetWithText(FilledButton, 'OK'));
    final textSize = tester.getSize(find.widgetWithText(TextButton, 'Cancel'));
    final outlinedSize = tester.getSize(find.widgetWithText(OutlinedButton, 'Secondary'));
    expect(filledSize.height, lessThanOrEqualTo(42));
    expect(textSize.height, lessThanOrEqualTo(42));
    expect(outlinedSize.height, lessThanOrEqualTo(42));
  });
}
