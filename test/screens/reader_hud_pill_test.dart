import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/reader_hud_pill.dart';

void main() {
  testWidgets('ReaderHudPill formats text without "p" prefix and respects toggles',
      (tester) async {
    final fixedTime = DateTime(2026, 10, 26, 22, 45); // 10:45 PM

    // All enabled
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderHudPill(
            currentPage: 14,
            totalPages: 32,
            showPageNumber: true,
            showBattery: true,
            showClock: true,
            batteryLevel: 94,
            currentTime: fixedTime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('14 / 32 • 94% • 10:45 PM'), findsOneWidget);
    // Explicitly assert that 'p' or 'p.' does not appear
    expect(find.textContaining(RegExp(r'\bp\.?\b', caseSensitive: false)),
        findsNothing);
  });

  testWidgets('ReaderHudPill only shows page number when battery and clock are off',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderHudPill(
            currentPage: 5,
            totalPages: 20,
            showPageNumber: true,
            showBattery: false,
            showClock: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('5 / 20'), findsOneWidget);
    expect(find.textContaining('•'), findsNothing);
    // Renders bare floating text with no pill wrapper or backdrop blur.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ClipRRect), findsNothing);
  });

  testWidgets('ReaderHudPill is completely hidden when all toggles are false',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderHudPill(
            currentPage: 5,
            totalPages: 20,
            showPageNumber: false,
            showBattery: false,
            showClock: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ReaderHudPill), findsOneWidget);
    expect(find.byType(ClipRRect), findsNothing);
    expect(find.textContaining('5'), findsNothing);
  });
}
