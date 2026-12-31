import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/mihon_filter_list.dart';
import 'package:koma/screens/search/mihon_select_picker.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/koma_typography.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpFilterList(
    WidgetTester tester,
    List<MihonFilter> filters,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MihonFilterList(filters: filters),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a large Select opens the lazy searchable picker', (tester) async {
    final filter = MihonFilterSelect(
      'Sort by',
      values: [for (var i = 0; i < 500; i++) 'Value $i'],
      state: 0,
    );

    await pumpFilterList(tester, [filter]);

    // DropdownButton lays out every item to size itself; a 500-value select
    // must not go through it.
    expect(find.byType(DropdownButton<int>), findsNothing);
    expect(find.byType(MihonSelectPicker), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mihon-select-row-Sort by')));
    await tester.pumpAndSettle();

    expect(find.byType(MihonSelectPicker), findsOneWidget);
    // Only the rows in view are built.
    expect(find.text('Value 499'), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'Value 499');
    await tester.pumpAndSettle();

    // The field itself also contains the query text, so assert on the row key.
    final row = find.byKey(const ValueKey('mihon-select-499'));
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(filter.state, 499);
    expect(find.byType(MihonSelectPicker), findsNothing);
  });

  testWidgets('the inline picker keeps its list with the keyboard open',
      (tester) async {
    final filter = MihonFilterSelect(
      'Sort by',
      values: [for (var i = 0; i < 500; i++) 'Value $i'],
      state: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              devicePixelRatio: 1,
              viewInsets: EdgeInsets.only(bottom: 320),
            ),
            child: SingleChildScrollView(
              child: MihonFilterList(filters: [filter]),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('mihon-select-row-Sort by')));
    await tester.pumpAndSettle();

    // The host sheet already insets itself for the keyboard. If the picker
    // insets a second time its list collapses to nothing on focus.
    final list = find.byType(ListView);
    expect(list, findsOneWidget);
    expect(tester.getSize(list).height, greaterThan(200));
  });

  testWidgets('a replaced filter tree collapses the expanded picker',
      (tester) async {
    MihonFilterSelect select() => MihonFilterSelect(
          'Sort by',
          values: [for (var i = 0; i < 500; i++) 'Value $i'],
          state: 0,
        );

    await pumpFilterList(tester, [select()]);
    await tester.tap(find.byKey(const ValueKey('mihon-select-row-Sort by')));
    await tester.pumpAndSettle();
    expect(find.byType(MihonSelectPicker), findsOneWidget);

    // A new filter list with a NEW identity must not leave a picker open on
    // a slot that now describes a different Select.
    await pumpFilterList(tester, [select()]);
    expect(find.byType(MihonSelectPicker), findsNothing);
  });

  testWidgets('a small Select keeps the inline dropdown', (tester) async {
    final filter = MihonFilterSelect(
      'Order',
      values: const ['Popular', 'Newest', 'Oldest'],
      state: 1,
    );

    await pumpFilterList(tester, [filter]);

    expect(find.byType(DropdownButton<int>), findsOneWidget);
    expect(find.byKey(const ValueKey('mihon-select-row-Order')), findsNothing);
  });

  testWidgets('collapsed extension cards never hit the native filter bridge',
      (tester) async {
    const channel = MethodChannel('test/koma-mihon-collapsed');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getFilters' => <Object?>[],
        'search' => <String, Object?>{'entries': <Object?>[], 'hasMore': false},
        _ => null,
      };
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    SharedPreferences.setMockInitialValues({});
    final service = MihonExtensionService(channel: channel);
    MihonExtensionService.setInstanceForTesting(service);
    addTearDown(() => MihonExtensionService.setInstanceForTesting(
          MihonExtensionService(),
        ));

    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([
      for (var i = 1; i <= 2; i++)
        MihonSourceAdapter(
          sourceId: '$i',
          sourceName: 'Extension $i',
          baseUrl: 'https://example$i.test',
          service: service,
        ),
    ]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: MaterialApp(theme: AppTheme.pureDark, home: const SearchScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // On All Sources, the Filter button is hidden and no extension hits getFilters.
    expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);
    expect(calls.where((call) => call.method == 'getFilters'), isEmpty);

    // Selecting Extension 1 and opening Filters only loads Extension 1, never Extension 2.
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Extension 1').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
    await tester.pumpAndSettle();

    final filterCalls = calls.where((call) => call.method == 'getFilters').toList();
    expect(filterCalls, hasLength(1));
    expect((filterCalls.single.arguments as Map)['sourceId'], '1');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'select triggers right-align flush and inline picker aligns with card content using KomaText roles',
      (tester) async {
    tester.view.physicalSize = const Size(400, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final orderBy = MihonFilterSelect(
      'Order By',
      values: const ['Relevance', 'Latest', 'Popular'],
      state: 0,
    );
    final genres = MihonFilterSelect(
      'Genres',
      values: [
        'All',
        for (var i = 1; i <= 40; i++) 'Genre $i ($i)',
      ],
      state: 0,
    );

    await pumpFilterList(tester, [orderBy, genres]);

    final orderLabelRect = tester.getRect(find.text('Order By'));
    final genresLabelRect = tester.getRect(find.text('Genres'));
    expect(orderLabelRect.left, closeTo(genresLabelRect.left, 0.5));

    // Both the small DropdownButton trigger and large searchable trigger must
    // sit flush-right inside their cards (NOT stranded at the 50% midpoint).
    final dropdownTriggerRect =
        tester.getRect(find.byType(DropdownButton<int>));
    final pickerTriggerRect =
        tester.getRect(find.byKey(const ValueKey('mihon-select-row-Genres')));
    expect(
      pickerTriggerRect.right,
      greaterThan(330),
      reason: 'Large select trigger must right-align near the card right edge',
    );
    expect(
      (dropdownTriggerRect.right - pickerTriggerRect.right).abs(),
      lessThanOrEqualTo(12.0),
      reason: 'Small and large select triggers should align cleanly on the right',
    );

    // Filter labels must carry KomaText typography (Poppins + primary ink).
    final orderText = tester.widget<Text>(find.text('Order By'));
    expect(orderText.style?.fontFamily, kKomaFontFamily);
    expect(orderText.style?.fontSize, KomaText.sizeBody);

    // Expand inline picker: search field must align flush with "Genres" label
    // (no leftover 20px modal double-indent).
    await tester.tap(find.byKey(const ValueKey('mihon-select-row-Genres')));
    await tester.pumpAndSettle();

    final searchRect = tester.getRect(find.byType(TextField));
    expect(
      searchRect.left,
      closeTo(genresLabelRect.left, 1.0),
      reason: 'Inline picker search field must align flush with card content',
    );
    expect(
      searchRect.right,
      closeTo(pickerTriggerRect.right, 1.0),
      reason: 'Inline picker search field must span full card content width',
    );
    expect(tester.takeException(), isNull);
  });
}
