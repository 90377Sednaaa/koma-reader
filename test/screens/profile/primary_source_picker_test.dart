import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/profile/primary_source_sheet.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('primary source sheet scrolls to the last installed extension',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = MihonExtensionService(
      channel: const MethodChannel('test/koma-source-picker'),
    );
    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([
      for (var i = 1; i <= 40; i++)
        MihonSourceAdapter(
          sourceId: '$i',
          sourceName: 'Extension $i',
          baseUrl: 'https://example$i.test',
          service: service,
        ),
    ]);

    String? picked;
    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            // The real sheet bounds the body to 85% of the screen; a short box
            // here reproduces the same clipping pressure.
            body: SizedBox(
              height: 420,
              child: PrimarySourceSheet(onSelected: (id) => picked = id),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Forty extensions cannot fit: the tail starts off-screen.
    expect(find.text('Extension 40'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Extension 40'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Extension 40'), findsOneWidget);

    await tester.tap(find.text('Extension 40'));
    await tester.pump();

    expect(picked, 'mihon_40');
    expect(tester.takeException(), isNull);
  });

  testWidgets('primary source sheet lists original sources first',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([
      MihonSourceAdapter(
        sourceId: '1',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
        service: MihonExtensionService(
          channel: const MethodChannel('test/koma-source-picker-empty'),
        ),
      ),
    ]);

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(body: PrimarySourceSheet(onSelected: (_) {})),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('KOMA ORIGINAL SOURCES'), findsOneWidget);
    expect(find.text('COMMUNITY EXTENSIONS'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.text('EN'), findsOneWidget);
    expect(find.text('Local source'), findsOneWidget);
  });

  testWidgets(
      'primary source sheet shows language acronyms to distinguish multi-language sources',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = MihonExtensionService(
      channel: const MethodChannel('test/koma-source-picker-langs'),
    );
    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([
      MihonSourceAdapter(
        sourceId: '1',
        sourceName: 'MangaDex',
        baseUrl: 'https://mangadex.org',
        lang: 'en',
        service: service,
      ),
      MihonSourceAdapter(
        sourceId: '2',
        sourceName: 'MangaDex',
        baseUrl: 'https://mangadex.org',
        lang: 'id',
        service: service,
      ),
      MihonSourceAdapter(
        sourceId: '3',
        sourceName: 'MangaDex',
        baseUrl: 'https://mangadex.org',
        lang: 'pt-br',
        service: service,
      ),
    ]);

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(body: PrimarySourceSheet(onSelected: (_) {})),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('MangaDex'), findsNWidgets(3));
    expect(find.text('EN'), findsOneWidget);
    expect(find.text('ID'), findsOneWidget);
    expect(find.text('PT-BR'), findsOneWidget);
  });
}
