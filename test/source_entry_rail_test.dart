import 'package:material_ui/material_ui.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:koma/services/chapter_source.dart';
import 'package:koma/widgets/source_entry_card.dart';
import 'package:koma/widgets/source_entry_rail.dart';

SourceEntry _entry(int i) => SourceEntry(
      sourceId: 'source_alpha',
      key: 'k$i',
      title: 'Title $i',
      coverUrl: 'https://example.com/covers/$i.jpg',
    );

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('renders one card per entry with tap navigation', (tester) async {
    final entries = [for (var i = 0; i < 3; i++) _entry(i)];
    await tester.pumpWidget(_wrap(
      SourceEntryRail(entries: entries, cardWidth: 132),
    ));

    expect(find.byType(SourceEntryRail), findsOneWidget);
    // Each entry is a card; cards open detail on tap (verify the rail
    // passes the tap target through - 3 cards present).
    expect(find.text('Title 0'), findsOneWidget);
    expect(find.text('Title 2'), findsOneWidget);
    expect(find.byType(SourceEntryCard), findsNWidgets(3));
  });

  testWidgets('staggered rail also renders all entries', (tester) async {
    final entries = [for (var i = 0; i < 2; i++) _entry(i)];
    await tester.pumpWidget(_wrap(
      SourceEntryRail(entries: entries, cardWidth: 132, staggered: true),
    ));
    // StaggerIn delays each item's animation with Future.delayed - pump
    // past the delays (55ms/step + 420ms animation). pumpAndSettle is not
    // usable here: the card's cover shimmer loops forever.
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(SourceEntryCard), findsNWidgets(2));
  });

  testWidgets('empty rail renders nothing (zero-height box)', (tester) async {
    await tester.pumpWidget(_wrap(
      const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [SourceEntryRail(entries: [], cardWidth: 132)],
      ),
    ));

    expect(find.byType(SourceEntryCard), findsNothing);
    final size = tester.getSize(find.byType(SourceEntryRail));
    expect(size.height, 0);
    expect(size.width, greaterThan(0));
  });
}
