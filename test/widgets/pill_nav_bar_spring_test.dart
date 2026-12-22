import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/pill_nav_bar.dart';

void main() {
  testWidgets('the active pill springs to the tapped destination',
      (tester) async {
    var index = 0;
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
                    index: index,
                    onSelect: (i) => setState(() => index = i),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Slot width comes from the bar's inner row (the shell pads 16dp a side).
    final row = find.descendant(
      of: find.byType(PillNavBar),
      matching: find.byType(Row),
    );
    final slot = tester.getSize(row).width / 4;
    final pill = find.byKey(const Key('pill_nav_active_pill'));
    final startX = tester.getTopLeft(pill).dx;

    await tester.tap(find.text('Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final midX = tester.getTopLeft(pill).dx;
    expect(midX, greaterThan(startX), reason: 'the pill must start moving');
    expect(
      midX,
      lessThan(startX + slot * 2),
      reason: 'the pill is still in flight 80ms in',
    );

    // Verify smooth ease-out with zero spring overshoot near completion.
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      tester.getTopLeft(pill).dx,
      lessThanOrEqualTo(startX + slot * 2 + 0.5),
      reason: 'the pill must not bounce past its target slot',
    );

    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(pill).dx - startX,
      closeTo(slot * 2, 1.0),
    );
  });
}
