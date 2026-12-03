import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SearchScreen displays source scope chips even when search query is empty', (tester) async {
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

    // Verify 'All Sources' and 'Asura Scans' scope chips are visible without typing any text
    expect(find.text('All Sources'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);
  });
}
