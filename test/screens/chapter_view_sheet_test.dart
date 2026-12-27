import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter_view_options.dart';
import 'package:koma/screens/detail/chapter_view_sheet.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  Widget buildTestSheet({
    ChapterViewOptions options = const ChapterViewOptions(),
    List<String> originKeys = const ['official', 'unofficial', 'group:Asura Scans'],
    Map<String, int> originCounts = const <String, int>{},
    int totalChapterCount = 0,
    ValueChanged<ChapterViewOptions>? onChanged,
    VoidCallback? onSaveDefault,
    bool hasSavedDefault = false,
  }) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () {
                showChapterViewSheet(
                  context: context,
                  options: options,
                  originKeys: originKeys,
                  originCounts: originCounts,
                  totalChapterCount: totalChapterCount,
                  onChanged: onChanged ?? (_) {},
                  onSaveDefault: onSaveDefault,
                  hasSavedDefault: hasSavedDefault,
                );
              },
              child: const Text('Open Sheet'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('ChapterViewSheet renders 3 tabs and switches tabs via taps',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    expect(find.byType(TabBar), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Sort'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);

    // Initial tab is Filter
    expect(find.text('Downloaded only'), findsOneWidget);
    expect(find.text('Unread only'), findsOneWidget);
    expect(find.text('Scanlator'), findsOneWidget);

    // Tap Sort tab
    await tester.tap(find.text('Sort'));
    await tester.pumpAndSettle();

    expect(find.text('Ascending'), findsOneWidget);
    expect(find.text('Descending'), findsOneWidget);

    // Tap Display tab
    await tester.tap(find.text('Display'));
    await tester.pumpAndSettle();

    expect(find.text('Source title'), findsOneWidget);
    expect(find.text('Chapter number'), findsOneWidget);
  });

  testWidgets('ChapterViewSheet swipes between tabs via TabBarView',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    expect(find.text('Downloaded only'), findsOneWidget);

    // Swipe left from Filter to Sort
    await tester.fling(find.text('Downloaded only'), const Offset(-450, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('Ascending'), findsOneWidget);

    // Swipe left from Sort to Display
    await tester.fling(find.text('Ascending'), const Offset(-450, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('Source title'), findsOneWidget);

    // Swipe backwards from Display to Sort
    await tester.fling(find.text('Source title'), const Offset(450, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('Ascending'), findsOneWidget);
  });

  testWidgets('ChapterViewSheet expands scanlator picker inline',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    expect(find.text('Release origins'), findsNothing);

    // Tap scanlator row to expand
    await tester.tap(find.text('Scanlator'));
    await tester.pumpAndSettle();

    expect(find.text('Release origins'), findsOneWidget);
    expect(find.text('Official'), findsOneWidget);
    expect(find.text('Unofficial'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);

    // Tap Done to close inline picker
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Release origins'), findsNothing);
  });

  testWidgets('ChapterViewSheet height interpolates immediately during tab switch',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    final tabViewFinder = find.byType(TabBarView);
    final filterHeight = tester.getSize(tabViewFinder).height;
    expect(filterHeight, greaterThan(250));

    // Switch to Sort tab and sample mid-animation (before settle).
    await tester.tap(find.text('Sort'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final midHeight = tester.getSize(tabViewFinder).height;
    expect(midHeight, lessThan(filterHeight));

    await tester.pumpAndSettle();
    final sortHeight = tester.getSize(tabViewFinder).height;
    expect(sortHeight, lessThan(midHeight));
  });

  testWidgets(
      'Scanlator picker omits phantom Official/Unofficial for named-group-only sources and isolates cleanly',
      (tester) async {
    ChapterViewOptions? latest;
    await tester.pumpWidget(
      buildTestSheet(
        originKeys: const ['group:Asura Scans', 'group:Reaper Scans'],
        originCounts: const {
          'group:Asura Scans': 12,
          'group:Reaper Scans': 8,
        },
        totalChapterCount: 20,
        onChanged: (next) => latest = next,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scanlator'));
    await tester.pumpAndSettle();

    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.text('Reaper Scans'), findsOneWidget);
    expect(find.text('Official'), findsNothing);
    expect(find.text('Unofficial'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('origin_only_group:Asura Scans')));
    await tester.pumpAndSettle();

    expect(latest?.hiddenOrigins, {'group:Reaper Scans'});
    expect(find.text('Asura Scans only'), findsOneWidget);
  });

  testWidgets(
      'Scanlator picker shows honest empty message when source reports no scanlator info',
      (tester) async {
    await tester.pumpWidget(
      buildTestSheet(
        originKeys: const [],
        totalChapterCount: 10,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    expect(find.text('No scanlator info from this source'), findsOneWidget);

    await tester.tap(find.text('Scanlator'));
    await tester.pumpAndSettle();

    expect(find.byType(CheckboxListTile), findsNothing);
    expect(
      find.text('This source does not report scanlator info for these chapters.'),
      findsOneWidget,
    );
  });
}
