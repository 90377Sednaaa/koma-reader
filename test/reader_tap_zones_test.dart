import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_tap_zone_layout.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Two chapters of three pages each.
class _PageSource extends ChapterSource {
  @override
  String get id => 'source_beta';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        for (var i = 1; i <= 2; i++)
          Chapter(
              id: 'c$i',
              number: i.toDouble(),
              title: 'Chapter $i',
              publishedAt: DateTime(2025, 2, 5 + i, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      [for (var i = 0; i < 3; i++) 'https://example.com/p${chapter.id}-$i.jpg'];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
}

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

Future<void> _pump(WidgetTester tester, Map<String, Object> prefs) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
    ],
    child: MaterialApp(
      home: ReaderScreen(source: _PageSource(), entry: _entry),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

double _counterOpacity(WidgetTester tester) => tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byKey(const ValueKey('reader_page_counter')),
        matching: find.byType(AnimatedOpacity),
      ).first,
    ).opacity;

void main() {
  testWidgets('tap zones page forward/backward when enabled without flashing chrome',
      (tester) async {
    await _pump(tester, {'reader_tap_paging': true});

    // Right third -> next page (LTR reading), and hides chrome for distraction-free reading.
    // The turn is animated, so one frame starts the scroll activity and the
    // next one carries it past the halfway point where the page is committed.
    await tester.tapAt(const Offset(670, 800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('2/3'), findsOneWidget);
    expect(_counterOpacity(tester), 1);

    // Left third -> previous page, chrome stays hidden.
    await tester.tapAt(const Offset(130, 800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('1/3'), findsOneWidget);
    expect(_counterOpacity(tester), 1);
  });

  testWidgets('center third toggles the chrome, position untouched',
      (tester) async {
    await _pump(tester, {'reader_tap_paging': true});

    // Fresh reader: chrome starts hidden, counter visible.
    expect(_counterOpacity(tester), 1);

    await tester.tapAt(const Offset(400, 800));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1/3'), findsOneWidget);
    expect(_counterOpacity(tester), 0);

    await tester.tapAt(const Offset(400, 800));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_counterOpacity(tester), 1);
  });

  testWidgets('tap zones stay off by default', (tester) async {
    await _pump(tester, {});

    // Edge tap with the setting off toggles the chrome, never pages.
    await tester.tapAt(const Offset(670, 800));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('RTL mirrors the zones: left third advances', (tester) async {
    await _pump(tester, {'reader_tap_paging': true, 'reader_mode': 'rtl'});

    await tester.tapAt(const Offset(130, 800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('2/3'), findsOneWidget);
  });

  testWidgets('an edge tap turns the page without waiting out kDoubleTapTimeout',
      (tester) async {
    await _pump(tester, {'reader_tap_paging': true});

    await tester.tapAt(const Offset(670, 800));
    await tester.pump(); // starts the page-turn animation
    await tester.pump(const Duration(milliseconds: 160));

    // kDoubleTapTimeout is 300 ms. While the double-tap recognizer was
    // registered on the whole surface, a single tap could not resolve until
    // that timeout expired, so nothing had moved by now.
    expect(find.text('2/3'), findsOneWidget);
  });

  testWidgets('rapid edge taps chain instead of dropping the second one',
      (tester) async {
    await _pump(tester, {'reader_tap_paging': true});

    await tester.tapAt(const Offset(670, 800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    // Second tap lands while the first turn is still animating. It must
    // advance from the page being turned *to*, not from the page the pager
    // happens to be passing through.
    await tester.tapAt(const Offset(670, 800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('3/3'), findsOneWidget);
  });

  testWidgets('vertical mode ignores tap zones entirely', (tester) async {
    await _pump(tester,
        {'reader_tap_paging': true, 'reader_mode': 'vertical'});

    // Fresh reader: chrome starts hidden, counter visible.
    expect(_counterOpacity(tester), 1);

    // Edge tap behaves like any other tap: chrome toggle, no paging.
    await tester.tapAt(const Offset(130, 800));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_counterOpacity(tester), 0);
  });

  test('Edge layout matches Mihon: left/right = Next, bottom-center = Prev, top/center = Menu',
      () {
    TapZoneAction at(double x, double y, {bool invert = false}) =>
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.edge,
          normalized: Offset(x, y),
          isRtl: false,
          invertTaps: invert,
        );

    // Left and right full-height columns -> Next
    expect(at(0.15, 0.15), TapZoneAction.next);
    expect(at(0.15, 0.50), TapZoneAction.next);
    expect(at(0.15, 0.85), TapZoneAction.next);
    expect(at(0.85, 0.15), TapZoneAction.next);
    expect(at(0.85, 0.50), TapZoneAction.next);
    expect(at(0.85, 0.85), TapZoneAction.next);

    // Center top two-thirds -> Menu
    expect(at(0.50, 0.15), TapZoneAction.menu);
    expect(at(0.50, 0.50), TapZoneAction.menu);

    // Center bottom third -> Prev
    expect(at(0.50, 0.85), TapZoneAction.prev);

    // Inverted flips Next <-> Prev while keeping Menu
    expect(at(0.15, 0.50, invert: true), TapZoneAction.prev);
    expect(at(0.85, 0.50, invert: true), TapZoneAction.prev);
    expect(at(0.50, 0.85, invert: true), TapZoneAction.next);
    expect(at(0.50, 0.50, invert: true), TapZoneAction.menu);
  });

  testWidgets(
      'tap zone overlay stays visible behind settings sheet and fades out only after sheet closes',
      (tester) async {
    await _pump(tester, {});

    // Reveal chrome first (starts hidden on open), then open Reader Settings.
    await tester.tapAt(const Offset(400, 800));
    await tester.pump(const Duration(milliseconds: 300));

    // Open Reader Settings sheet from the bottom dock.
    await tester.tap(find.byKey(const ValueKey('reader_settings_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // Switch to Navigation tab and tap Edge.
    await tester.tap(find.text('Navigation'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('reader_tap_zone_edge')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Overlay is rendered inside ReaderScreen (below the modal sheet) and stays
    // solid even after 3 seconds while the sheet remains open.
    expect(find.byKey(const ValueKey('reader_tap_zone_overlay')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    final whileOpen = tester.widget<AnimatedOpacity>(
      find.byKey(const ValueKey('reader_tap_zone_overlay')),
    );
    expect(whileOpen.opacity, 1.0);

    // Dismiss the bottom sheet by tapping the barrier near the top.
    await tester.tapAt(const Offset(400, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Still visible right after closing, then fades and unmounts after timer.
    expect(find.byKey(const ValueKey('reader_tap_zone_overlay')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1900));
    expect(find.byKey(const ValueKey('reader_tap_zone_overlay')), findsNothing);
  });
}
