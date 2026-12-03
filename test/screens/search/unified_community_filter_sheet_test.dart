import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/screens/search/mihon_filter_list.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/koma-mihon-filters-unified');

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

  /// Every source card starts folded in All scope, and a community extension
  /// loads its filters on unfold (one native call, on demand).
  Future<void> openCommunityCard(WidgetTester tester) async {
    await tester.tap(find.text('Asura Scans').last);
    await tester.pumpAndSettle();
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

  testWidgets('Community extensions render inline SectionCards without any "Set up" button',
      (tester) async {
    mockHost();
    await pumpSearch(tester);

    // Open filter sheet
    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    await openCommunityCard(tester);

    // Verify there is NO "Set up" or "Edit" button
    expect(find.text('Set up'), findsNothing);
    expect(find.text('Edit'), findsNothing);

    // Verify Asura Scans has its own section card with inline filters
    expect(find.text('Asura Scans'), findsWidgets);
    expect(find.text('Genres'), findsOneWidget);
    final actionChip = find.descendant(of: find.byType(MihonFilterList), matching: find.text('Action'));
    expect(actionChip, findsOneWidget);
    final romanceChip = find.descendant(of: find.byType(MihonFilterList), matching: find.text('Romance'));
    expect(romanceChip, findsOneWidget);

    // Tap Action to include it
    await tester.tap(actionChip);
    await tester.pumpAndSettle();

    // Verify card header shows active count
    expect(find.text('1 active'), findsOneWidget);

    // Tap the unified Apply button at the bottom
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    // Sheet dismissed
    expect(find.text('Filters'), findsNothing);

    // Search query was sent with the filter
    final searchCalls = calls.where((c) => c.method == 'search').toList();
    expect(searchCalls, isNotEmpty);
  });

  testWidgets('Clear all wipes inline community extension filters', (tester) async {
    mockHost();
    await pumpSearch(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    await openCommunityCard(tester);

    final actionChip = find.descendant(of: find.byType(MihonFilterList), matching: find.text('Action'));
    await tester.tap(actionChip);
    await tester.pumpAndSettle();
    expect(find.text('1 active'), findsOneWidget);

    // Tap "Clear all"
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();

    expect(find.text('1 active'), findsNothing);
  });
}
