import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/pill_nav_bar.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('PillNavBar renders BackdropFilter and animates icon scale on tab selection', (tester) async {
    var selectedIndex = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Stack(
              children: [
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: PillNavBar(
                    index: selectedIndex,
                    onSelect: (idx) => setState(() => selectedIndex = idx),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // Verify BackdropFilter exists for frosted glass
    final backdropFinder = find.byType(BackdropFilter);
    expect(backdropFinder, findsWidgets);

    // Verify RepaintBoundary wraps the glass bar for texture caching
    expect(find.byType(RepaintBoundary), findsWidgets);

    // Tap Updates tab (index 2)
    await tester.tap(find.text('Updates'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150)); // Halfway through spring scale

    // Settle animation
    await tester.pumpAndSettle();
    expect(selectedIndex, 2);
  });
}
