import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/screens/reader/reader_screen.dart';

void main() {
  testWidgets('re-reports the height when a child resizes without rebuilding '
      'the tile', (tester) async {
    final heights = <double>[];
    final tileHeight = ValueNotifier<double>(100);
    addTearDown(tileHeight.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ReaderVerticalTile(
            onHeight: heights.add,
            child: ValueListenableBuilder<double>(
              valueListenable: tileHeight,
              builder: (_, h, _) => SizedBox(width: 200, height: h),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(heights, contains(100));

    // The ValueListenableBuilder rebuilds only its own subtree; the tile
    // above it never calls didUpdateWidget. This is exactly what happens
    // when CachedNetworkImage swaps its 400px placeholder for the decoded
    // page inside the vertical strip.
    tileHeight.value = 260;
    await tester.pump();
    await tester.pump();

    expect(heights, contains(260),
        reason: 'the decoded page height must replace the placeholder height');
    expect(heights.last, 260);
  });

  testWidgets('reports each distinct height once and skips empty layouts',
      (tester) async {
    final heights = <double>[];
    final tileHeight = ValueNotifier<double>(120);
    addTearDown(tileHeight.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ReaderVerticalTile(
            onHeight: heights.add,
            child: ValueListenableBuilder<double>(
              valueListenable: tileHeight,
              builder: (_, h, _) => SizedBox(width: 200, height: h),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(heights, [120]);

    tileHeight.value = 300;
    await tester.pump();
    await tester.pump();
    expect(heights, [120, 300]);
  });
}
