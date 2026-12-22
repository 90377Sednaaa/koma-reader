import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/screens/search/mihon_filter_sheet.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/koma_glass_sheet.dart';

void main() {
  List<MihonFilter> buildFilters() => [
        MihonFilterSort('Order', values: ['Popularity', 'Latest'], selectedIndex: 0, ascending: false),
        MihonFilterTriState('Action', state: 0),
        MihonFilterCheckBox('Completed Only', state: false),
      ];

  Future<void> pumpSheet(
    WidgetTester tester,
    MihonFilterSheet sheet, {
    void Function(MihonFilterResult?)? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final result = await showModalBottomSheet<MihonFilterResult>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => sheet,
                );
                onResult?.call(result);
              },
              child: const Text('Open Filters'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Filters'));
    await tester.pumpAndSettle();
  }

  testWidgets('MihonFilterSheet renders filters and applies changes', (tester) async {
    MihonFilterResult? captured;

    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'Asura Scans',
        filters: buildFilters(),
        onApply: (result) => captured = result,
      ),
    );

    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Filter the browse feeds'), findsOneWidget);
    // The source card names the extension exactly like the Search tab does.
    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.text('EN extension filters'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('Completed Only'), findsOneWidget);
    // Nothing is set yet, so there is nothing to clear.
    expect(find.text('Clear all'), findsNothing);

    // TriState cycles 0 (ignore) -> 1 (include).
    await tester.tap(find.text('Action'));
    await tester.pumpAndSettle();

    // The card badge reports how many filters actually differ from defaults.
    expect(find.text('1 active'), findsOneWidget);
    expect(find.text('Clear all'), findsOneWidget);

    await tester.tap(find.textContaining('Apply'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.activeCount, 1);
    expect(captured!.isActive, isTrue);
    final tristate = captured!.applied.firstWhere((f) => f['name'] == 'Action');
    expect(tristate['state'], 1);
  });

  testWidgets('an untouched sheet applies as inactive - no false positives', (tester) async {
    MihonFilterResult? captured;

    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'Asura Scans',
        filters: buildFilters(),
        onApply: (result) => captured = result,
      ),
    );

    // The serialized list is full (every filter, untouched), yet nothing is set.
    expect(find.text('Apply'), findsOneWidget);
    expect(find.text('Clear all'), findsNothing);
    expect(find.textContaining('active'), findsNothing);

    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.applied, isNotEmpty);
    expect(captured!.activeCount, 0);
    expect(captured!.isActive, isFalse);
  });

  testWidgets('reopening shows previously applied values', (tester) async {
    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'Asura Scans',
        filters: buildFilters(),
        applied: const [
          {'type': 'tristate', 'name': 'Action', 'state': 1},
        ],
      ),
    );

    // The include state survived the round trip instead of snapping back.
    expect(find.text('1 active'), findsOneWidget);
  });

  testWidgets('Clear all is local: Cancel after Clear all changes nothing',
      (tester) async {
    MihonFilterResult? captured;
    var closed = false;

    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'Asura Scans',
        filters: buildFilters(),
        applied: const [
          {'type': 'tristate', 'name': 'Action', 'state': 1},
        ],
        onApply: (result) => captured = result,
      ),
      onResult: (result) {
        closed = true;
        expect(result, isNull, reason: 'Cancel must not pop a result');
      },
    );

    expect(find.text('1 active'), findsOneWidget);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();

    // Clear all only cleared the working copy on screen...
    expect(find.text('1 active'), findsNothing);
    expect(find.text('Clear all'), findsNothing);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // ...so the parent never heard about it.
    expect(captured, isNull);
    expect(closed, isTrue);
  });

  testWidgets('Apply after Clear all commits the cleared state', (tester) async {
    MihonFilterResult? captured;

    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'Asura Scans',
        filters: buildFilters(),
        applied: const [
          {'type': 'tristate', 'name': 'Action', 'state': 2},
        ],
        onApply: (result) => captured = result,
      ),
    );

    expect(find.text('1 active'), findsOneWidget);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.activeCount, 0);
    final tristate = captured!.applied.firstWhere((f) => f['name'] == 'Action');
    expect(tristate['state'], 0);
  });

  testWidgets('long groups fold and expose a chip search field', (tester) async {
    final genres = List.generate(40, (i) => 'Genre $i');
    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'MangaFire',
        filters: [
          MihonFilterGroup('Genres', items: [
            for (final genre in genres) MihonFilterTriState(genre),
          ]),
        ],
      ),
    );

    expect(find.text('Show all 40'), findsOneWidget);
    // Only the folded window is built: the 40th chip is never laid out.
    expect(find.text('Genre 39'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);

    // The card header sits above the list now, so the fold control can start
    // below the sheet's visible area on a short test viewport.
    await tester.ensureVisible(find.text('Show all 40'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show all 40'));
    await tester.pumpAndSettle();

    expect(find.text('Genre 39'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);
  });

  testWidgets('a group of selects is rendered instead of silently dropped', (tester) async {
    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'MangaFire',
        filters: [
          MihonFilterGroup('Mode', items: [
            MihonFilterSelect('Reading order', values: ['Default', 'Chronological']),
          ]),
        ],
      ),
    );

    expect(find.text('Reading order'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
  });

  testWidgets('a failed native load keeps the chrome and offers Retry', (tester) async {
    const channel = MethodChannel('test/koma-mihon-sheet-error');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'METHOD_ERROR', message: 'boom');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await pumpSheet(
      tester,
      MihonFilterSheet(
        sourceName: 'Asura Scans',
        sourceId: '12345',
        lang: 'es',
        service: MihonExtensionService(channel: channel),
        fetchTimeout: const Duration(milliseconds: 200),
      ),
    );

    // The sheet still reads as the same surface: header, source card, footer.
    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.text('ES extension filters'), findsOneWidget);
    expect(find.textContaining('Could not load filters'), findsOneWidget);
    expect(find.textContaining('boom'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Apply'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'uses KomaGlassSheet without top close button and uses onPrimary on solid Apply',
      (tester) async {
    const channel = MethodChannel('test/koma-mihon-sheet-chrome');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => <dynamic>[]);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final catppuccinLight = AppTheme.buildTheme(
      preset: AppThemePreset.catppuccin,
      brightness: Brightness.light,
    );
    final colors = catppuccinLight.extension<KomaColors>()!;

    await tester.pumpWidget(
      MaterialApp(
        theme: catppuccinLight,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showMihonFilterSheet(
                context: context,
                sourceName: 'Asura Scans',
                sourceId: '12345',
                service: MihonExtensionService(channel: channel),
              ),
              child: const Text('Open Filters'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Filters'));
    await tester.pumpAndSettle();

    expect(find.byType(KomaGlassSheet), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    final applyBox = tester.widget<Container>(
      find.ancestor(
        of: find.text('Apply'),
        matching: find.byType(Container),
      ).first,
    );
    final applyDeco = applyBox.decoration! as BoxDecoration;
    expect(applyDeco.gradient, isNull);
    expect(applyDeco.color, colors.primary);
    expect(applyDeco.boxShadow, isNull);

    final applyText = tester.widget<Text>(find.text('Apply'));
    expect(applyText.style?.color, colors.onPrimary);
  });
}
