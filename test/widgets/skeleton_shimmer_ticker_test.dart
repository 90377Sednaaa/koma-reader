import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/skeleton.dart';

void main() {
  Widget tree(Widget child, {bool tickerEnabled = true}) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(
        body: TickerMode(
          enabled: tickerEnabled,
          child: Center(child: child),
        ),
      ),
    );
  }

  testWidgets('many skeletons share one clock', (tester) async {
    await tester.pumpWidget(
      tree(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SkeletonBox(width: 100, height: 20),
            SkeletonBox(width: 100, height: 20),
            SkeletonCover(height: 60),
          ],
        ),
      ),
    );

    expect(ShimmerTicker.instance.registeredSkeletons, 3,
        reason: 'one clock, three subscribers');

    final start = ShimmerTicker.instance.phase.value;
    await tester.pump(const Duration(milliseconds: 300));
    final after = ShimmerTicker.instance.phase.value;

    expect(after, isNot(start), reason: 'the shared phase advances');
    expect(after, inInclusiveRange(0, 1));
  });

  testWidgets('offstage skeletons release the clock and stop the sweep',
      (tester) async {
    await tester.pumpWidget(
      tree(const SkeletonBox(width: 100, height: 100)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(ShimmerTicker.instance.registeredSkeletons, 1);

    // A disabled TickerMode is what an offstage IndexedStack tab looks like.
    await tester.pumpWidget(
      tree(const SkeletonBox(width: 100, height: 100), tickerEnabled: false),
    );
    expect(ShimmerTicker.instance.registeredSkeletons, 0,
        reason: 'an invisible skeleton must not keep a frame callback alive');

    final frozen = ShimmerTicker.instance.phase.value;
    await tester.pump(const Duration(milliseconds: 400));
    expect(ShimmerTicker.instance.phase.value, frozen);

    // Leaving the tree entirely also drops the registration.
    await tester.pumpWidget(const SizedBox());
    expect(ShimmerTicker.instance.registeredSkeletons, 0);
  });
}
