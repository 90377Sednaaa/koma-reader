import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/mihon_filter_list.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/infinite_source_grid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/koma-mihon-filters');

  late MihonExtensionService service;
  late List<MethodCall> calls;

  setUp(() {
    calls = <MethodCall>[];
    service = MihonExtensionService(channel: channel);
    MihonExtensionService.setInstanceForTesting(service);
  });

  tearDown(() {
    MihonExtensionService.setInstanceForTesting(MihonExtensionService());
  });

  void mockHost({List<Map<String, dynamic>>? filters}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getFilters' => filters ??
            [
              {
                'type': 'group',
                'name': 'Genres',
                'items': [
                  {'type': 'tristate', 'name': 'Action', 'state': 0},
                  {'type': 'tristate', 'name': 'Romance', 'state': 0},
                ],
              },
            ],
        'search' => {'entries': <dynamic>[], 'hasMore': false},
        _ => null,
      };
    });
  }

  Future<CatalogProvider> pumpSearch(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([
      MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
        service: service,
      ),
    ]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<CatalogProvider>.value(value: catalog)],
        child: MaterialApp(theme: AppTheme.pureDark, home: const SearchScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return catalog;
  }

  Finder inMihonList(Finder matching) =>
      find.descendant(of: find.byType(MihonFilterList), matching: matching);

  /// Every source card starts folded in All scope, and a community extension
  /// loads its filters on unfold (one native call, on demand).
  Future<void> openCommunityCard(WidgetTester tester) async {
    await tester.tap(find.text('Asura Scans').last);
    await tester.pumpAndSettle();
  }

  testWidgets('All sources exposes community extension filters inline without Set up button',
      (tester) async {
    mockHost();
    await pumpSearch(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    await openCommunityCard(tester);

    expect(find.text('Set up'), findsNothing);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Asura Scans'), findsWidgets);
    expect(calls.any((call) => call.method == 'getFilters'), isTrue);
    expect(find.text('Genres'), findsOneWidget);
    expect(inMihonList(find.text('Action')), findsOneWidget);
  });

  testWidgets('applying a community filter commits and leaves browse mode', (tester) async {
    mockHost();
    await pumpSearch(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    await openCommunityCard(tester);

    await tester.tap(inMihonList(find.text('Action')));
    await tester.pumpAndSettle();
    expect(find.text('1 active'), findsOneWidget);

    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    // Committed: the sheet is gone and specific-source search results resolve
    expect(find.text('Filters'), findsNothing);
    expect(find.byType(InfiniteSourceGrid), findsOneWidget);

    final search = calls.where((call) => call.method == 'search').toList();
    expect(search, isNotEmpty);
    final args = search.first.arguments as Map;
    final filters = args['filters'] as List;
    final applied = filters.firstWhere((f) => (f as Map)['name'] == 'Genres') as Map;
    final items = applied['items'] as List;
    expect((items.first as Map)['state'], 1);
  });

  testWidgets('a failing native filter load becomes an in-sheet Retry, not a crash',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'getFilters') {
        throw PlatformException(code: 'METHOD_ERROR', message: 'boom');
      }
      return null;
    });
    await pumpSearch(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    await openCommunityCard(tester);

    // The failure is surfaced WITH the native reason instead of a bare
    // "no filters" dead end.
    expect(find.textContaining('Could not load filters'), findsOneWidget);
    expect(find.textContaining('boom'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopening the sheet preserves the applied filter count', (tester) async {
    mockHost();
    await pumpSearch(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    await openCommunityCard(tester);

    await tester.tap(inMihonList(find.text('Action')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    // Reopen sheet
    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();

    expect(find.text('1 active'), findsOneWidget);
  });
}
