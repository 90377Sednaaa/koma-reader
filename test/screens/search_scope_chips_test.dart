import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'SearchScreen defaults to All Sources dropdown and opens Source Picker sheet',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();
    final extAdapter = MihonSourceAdapter(
      sourceId: '12345',
      sourceName: 'Asura Scans',
      baseUrl: 'https://asuracomic.net',
    );
    await catalog.registerExtensionSources([extAdapter]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(),
        ),
      ),
    );
    await tester.pump();

    // Defaults to All Sources via dropdown trigger (no horizontal source chips).
    expect(find.byKey(const ValueKey('search_source_dropdown')), findsOneWidget);
    expect(find.text('All Sources'), findsOneWidget);
    expect(find.text('Asura Scans'), findsNothing);

    // Tapping the dropdown opens the Source Picker bottom sheet.
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('Search source'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);

    // Selecting a source closes the sheet and updates the dropdown trigger.
    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();
    expect(find.text('Search source'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search_source_dropdown')),
        matching: find.text('Asura Scans'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'Filter sheet requires picking a specific source when on All Sources',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();
    final extAdapter = MihonSourceAdapter(
      sourceId: '12345',
      sourceName: 'Asura Scans',
      baseUrl: 'https://asuracomic.net',
    );
    await catalog.registerExtensionSources([extAdapter]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(),
        ),
      ),
    );
    await tester.pump();

    // Opening Filters while on All Sources prompts to pick a specific source
    // first, with no "All" filter option and no Apply button yet.
    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
    await tester.pumpAndSettle();
    expect(find.text('Filter by source'), findsOneWidget);
    expect(
      find.text('Pick a specific source to filter its catalog.'),
      findsOneWidget,
    );
    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.text('Apply'), findsNothing);
  });
}
