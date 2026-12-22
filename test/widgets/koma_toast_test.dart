import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/koma_toast.dart';

void main() {
  testWidgets('showKomaToast inserts top-positioned overlay with animation and dismisses', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () {
                showKomaToast(
                  context,
                  message: 'Saved to your library',
                  icon: Icons.bookmark_added_rounded,
                  duration: const Duration(milliseconds: 500),
                );
              },
              child: const Text('Show Toast'),
            ),
          ),
        ),
      ),
    ));

    // Tap button to show toast
    await tester.tap(find.text('Show Toast'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));

    // Toast is visible in overlay
    expect(find.text('Saved to your library'), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_added_rounded), findsOneWidget);

    // Verify it is positioned near top of screen
    final toastFinder = find.text('Saved to your library');
    final topLeft = tester.getTopLeft(toastFinder);
    expect(topLeft.dy, lessThan(120));

    // Fast-forward past dismissal duration
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));

    // Toast is dismissed
    expect(find.text('Saved to your library'), findsNothing);
  });
}
