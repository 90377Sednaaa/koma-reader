import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/widgets/source_entry_card.dart';

void main() {
  testWidgets('SourceEntryCard hides source badge by default', (tester) async {
    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'test-key',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceEntryCard(entry: entry, width: 140),
        ),
      ),
    );

    // The badge text SOURCE_ALPHA should NOT be found when showSourceBadge defaults to false
    expect(find.text('SOURCE_ALPHA'), findsNothing);
  });

  testWidgets('SourceEntryCard shows badge when explicitly requested', (tester) async {
    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'test-key',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceEntryCard(entry: entry, width: 140, showSourceBadge: true),
        ),
      ),
    );

    expect(find.text('SOURCE_ALPHA'), findsOneWidget);
  });
}
