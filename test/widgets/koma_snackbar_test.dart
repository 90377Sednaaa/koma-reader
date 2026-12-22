import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/koma_snackbar.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('showKomaSnackbar displays message and action, auto-dismisses after duration', (tester) async {
    var undone = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                showKomaSnackbar(
                  context,
                  message: 'Marked "Title" as read',
                  actionLabel: 'Undo',
                  onAction: () => undone = true,
                  duration: const Duration(seconds: 3),
                );
              },
              child: const Text('Show'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // Entrance animation

    expect(find.text('Marked "Title" as read'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    expect(undone, isTrue);

    // Fast-forward past 3 seconds
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300)); // Exit animation

    expect(find.text('Marked "Title" as read'), findsNothing);
  });

  testWidgets('subtitle keeps a long title on one muted line', (tester) async {
    const longTitle =
        '"Ano Toki Tasukete Itadaita Monster Musume desu." Isekai Oss...';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showKomaSnackbar(
                context,
                message: 'Marked as read',
                subtitle: longTitle,
                actionLabel: 'Undo',
                onAction: () {},
              ),
              child: const Text('Show'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Marked as read'), findsOneWidget);
    // The affected series is still named, but never as the wrapped headline.
    final subtitle = tester.widget<Text>(find.text(longTitle));
    expect(subtitle.maxLines, 1);
    expect(subtitle.overflow, TextOverflow.ellipsis);
  });

  testWidgets('snackbar clears the nav bar but hugs the bottom without one',
      (tester) async {
    Future<double> bottomOffsetFor(bool withNav) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            bottomNavigationBar: withNav
                ? const SizedBox(height: 70)
                : null,
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showKomaSnackbar(
                  context,
                  message: 'Done',
                  actionLabel: 'Undo',
                  onAction: () {},
                ),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Show'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final positioned = find.ancestor(
        of: find.text('Done'),
        matching: find.byType(Positioned),
      );
      final offset = tester.widget<Positioned>(positioned).bottom ?? -1;
      // Dismiss before re-pumping a different app tree.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 300));
      return offset;
    }

    expect(await bottomOffsetFor(false), 16);
    // The pill nav occupies 70dp + 10dp of bottom padding (80dp total) above
    // the safe-area inset; 96 leaves a 16dp breathing gap so the snackbar
    // reads as a separate floating element instead of crowding the nav.
    expect(await bottomOffsetFor(true), 96);
  });
}
