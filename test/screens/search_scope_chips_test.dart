import 'package:material_ui/material_ui.dart';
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
      'Filter button is hidden on All Sources and appears after selecting a specific source',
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

    // Filter button is hidden while on All Sources.
    expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);

    // Pick Asura Scans from the source dropdown.
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();

    // Now the Filter button appears and opens directly to Asura Scans filters.
    expect(find.byKey(const ValueKey('search_filter_button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
    await tester.pumpAndSettle();
    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Apply'), findsOneWidget);
  });

  testWidgets('Empty search field collapses suffixIcon slot to zero width',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();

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

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.suffixIconConstraints, const BoxConstraints());
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    await tester.enterText(find.byType(TextField), 'berserk');
    await tester.pump();
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(
      tester.getSize(find.byType(IconButton).last).width,
      greaterThanOrEqualTo(48),
    );
  });
}
