import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/screens/search/recent_search_bar.dart';
import 'package:koma/services/recent_search_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('store caps at 10, dedupes case-insensitively, most-recent-first',
      () async {
    final store = RecentSearchStore();
    for (var i = 0; i < 12; i++) {
      await store.add('query $i');
    }
    await store.add('Query 11'); // dedupe (case-insensitive) -> to front
    await store.add('  padded  '); // trimmed
    expect(store.queries.length, 10);
    expect(store.queries.first, 'padded');
    expect(store.queries[1], 'Query 11');
  });

  test('add skips empty queries', () async {
    final store = RecentSearchStore();
    await store.add('   ');
    expect(store.queries, isEmpty);
  });

  test('remove and clear persist', () async {
    final store = RecentSearchStore();
    await store.add('a');
    await store.add('b');
    await store.remove('a');
    expect(store.queries, ['b']);
    await store.clear();
    expect(store.queries, isEmpty);

    final reloaded = RecentSearchStore();
    await reloaded.load();
    expect(reloaded.queries, isEmpty);
  });

  test('queries survive a reload', () async {
    final store = RecentSearchStore();
    await store.add('solo leveling');
    await store.add('bunx');

    final reloaded = RecentSearchStore();
    await reloaded.load();
    expect(reloaded.queries, ['bunx', 'solo leveling']);
  });

  testWidgets('bar renders chips, taps and the clear chip', (tester) async {
    var tapped = '';
    var removed = '';
    var cleared = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RecentSearchBar(
          queries: const ['solo leveling', 'bunx'],
          onTap: (q) => tapped = q,
          onRemove: (q) => removed = q,
          onClear: () => cleared++,
        ),
      ),
    ));

    expect(find.text('Recent'), findsOneWidget);
    expect(find.text('solo leveling'), findsOneWidget);
    expect(find.text('bunx'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);

    await tester.tap(find.text('bunx'));
    expect(tapped, 'bunx');

    // The X removes one chip (bunx's close sits before solo leveling's).
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    expect(removed, 'solo leveling');

    await tester.tap(find.text('Clear'));
    expect(cleared, 1);
  });

  testWidgets('bar renders nothing when empty', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RecentSearchBar(
          queries: const [],
          onTap: (_) {},
          onRemove: (_) {},
          onClear: () {},
        ),
      ),
    ));

    expect(find.text('Recent'), findsNothing);
  });
}
