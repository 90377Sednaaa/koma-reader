import 'package:material_ui/material_ui.dart';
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

  /// Selects Asura Scans from the source dropdown and opens its filter sheet.
  Future<void> openAsuraFilters(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asura Scans').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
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
    await openAsuraFilters(tester);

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

    await openAsuraFilters(tester);

    final actionChip = find.descendant(of: find.byType(MihonFilterList), matching: find.text('Action'));
    await tester.tap(actionChip);
    await tester.pumpAndSettle();
    expect(find.text('1 active'), findsOneWidget);

    // Tap "Reset"
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();

    expect(find.text('1 active'), findsNothing);
  });

  testWidgets(
      'Filter sheet shows loading indicator during entrance delay and never flashes "does not expose search filters"',
      (tester) async {
    mockHost();
    await pumpSearch(tester);

    // Select Asura Scans first.
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asura Scans').last);
    await tester.pumpAndSettle();

    // Open filter sheet and pump only a single animation frame (mid-entrance,
    // before `whenSheetTransitionSettled` has fired `_loadMihonFilters`).
    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.textContaining('does not expose search filters'),
      findsNothing,
      reason: 'unloaded filters must show loading state, not empty-filter copy',
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // After transition settles, real filters render cleanly.
    await tester.pumpAndSettle();
    expect(find.text('Genres'), findsOneWidget);
    expect(calls.where((c) => c.method == 'getFilters').length, 1);

    // Close and reopen: cached filters hydrate immediately on Frame 0 with
    // zero extra channel call and zero spinner flash.
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Genres'), findsOneWidget);
    expect(find.textContaining('does not expose search filters'), findsNothing);
    expect(calls.where((c) => c.method == 'getFilters').length, 1);
  });

  testWidgets(
      'Empty getFilters response is not cached so Retry loads lazily populated filters',
      (tester) async {
    var getFilterAttempts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'getFilters') {
        getFilterAttempts++;
        if (getFilterAttempts == 1) return <dynamic>[];
        return [
          {
            'type': 'group',
            'name': 'Genres',
            'items': [
              {'type': 'tristate', 'name': 'Action', 'state': 0},
            ],
          },
        ];
      }
      if (call.method == 'search') {
        return {'entries': <dynamic>[], 'hasMore': false};
      }
      return null;
    });

    await pumpSearch(tester);
    await openAsuraFilters(tester);

    expect(
      find.text('Asura Scans does not expose search filters.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Genres'), findsOneWidget);
    expect(getFilterAttempts, 2);
  });
}
