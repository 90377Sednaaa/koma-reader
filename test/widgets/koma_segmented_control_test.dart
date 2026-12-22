import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/koma_segmented_control.dart';

const _segments = <KomaSegment<int>>[
  KomaSegment(value: 0, label: 'One'),
  KomaSegment(value: 1, label: 'Two'),
  KomaSegment(value: 2, label: 'Three'),
];

Widget _harness({
  required int value,
  required ValueChanged<int> onChanged,
  double width = 320,
}) {
  return MaterialApp(
    theme: AppTheme.pureDark,
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: KomaSegmentedControl<int>(
            value: value,
            onChanged: onChanged,
            segments: _segments,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('renders every segment and only the selected check', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(value: 1, onChanged: (_) {}));

    expect(find.text('One'), findsOneWidget);
    expect(find.text('Two'), findsOneWidget);
    expect(find.text('Three'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('tapping a segment reports its value', (tester) async {
    var picked = -1;
    await tester.pumpWidget(_harness(value: 0, onChanged: (v) => picked = v));

    await tester.tap(find.text('Three'));
    expect(picked, 2);

    await tester.pumpAndSettle();
  });

  testWidgets('exposes button and selected semantics per segment', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_harness(value: 2, onChanged: (_) {}));

    expect(find.bySemanticsLabel('Two'), findsOneWidget);
    final node = tester.getSemantics(find.bySemanticsLabel('Three'));
    expect(node.flagsCollection.isSelected, Tristate.isTrue);
    final other = tester.getSemantics(find.bySemanticsLabel('One'));
    expect(other.flagsCollection.isSelected, Tristate.isFalse);

    semantics.dispose();
  });

  testWidgets('the selection pill springs toward the tapped segment', (
    tester,
  ) async {
    var value = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 300,
                child: KomaSegmentedControl<int>(
                  value: value,
                  onChanged: (v) => setState(() => value = v),
                  segments: _segments,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pill = find.byKey(const Key('koma_segment_pill'));
    final startX = tester.getTopLeft(pill).dx;
    final slot = tester.getSize(pill).width;

    await tester.tap(find.text('Three'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final midX = tester.getTopLeft(pill).dx;
    expect(midX, greaterThan(startX), reason: 'the pill must start moving');

    await tester.pumpAndSettle();
    expect(tester.getTopLeft(pill).dx - startX, closeTo(slot * 2, 1.0));
  });

  testWidgets('an unknown value falls back to the first segment', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(value: 99, onChanged: (_) {}));
    await tester.pumpAndSettle();

    final pill = find.byKey(const Key('koma_segment_pill'));
    final control = find.byType(KomaSegmentedControl<int>);
    expect(
      tester.getTopLeft(pill).dx,
      closeTo(tester.getTopLeft(control).dx + 5.2, 2.0),
    );
  });
}
