import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/widgets/reader_mode_icon.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Two chapters of three pages each - enough to page within a chapter
/// and to flip modes.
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
      {Map<String, dynamic> extraParams = const {}}) async {
    return const [];
  }

  @override
  Future<SourceFeedPage> discover(
      {int page = 1,
      SourceFeed feed = SourceFeed.latest,
      Map<String, dynamic> extraParams = const {}}) async {
    return const SourceFeedPage.empty();
  }
}

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

Future<void> _pump(WidgetTester tester,
    {ReaderMode mode = ReaderMode.ltr}) async {
  // Taller-than-default surface: the mode sheet's rows must be tappable
  // (at 800x600 the third row lands below the fold).
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'reader_mode': mode.name});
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
  // Let chapter list + first page batch land. Explicit pumps, NOT
  // pumpAndSettle: fake image URLs keep the paged gallery's loading
  // builder (a looping DotsLoader) animating forever in tests.
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('page counter pill shows current/total pages', (tester) async {
    await _pump(tester);

    expect(find.byKey(const ValueKey('reader_page_counter')), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('counter follows the page as the reader advances', (tester) async {
    await _pump(tester);

    // Fling the page gallery itself (the pill is IgnorePointer).
    final gallery = find.byType(MangaPagedViewer);
    expect(gallery, findsOneWidget);
    await tester.fling(gallery, const Offset(-600, 0), 500);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('2 / 3'), findsOneWidget);
  });

  testWidgets('counter swaps with the chrome: hidden while bars show',
      (tester) async {
    await _pump(tester);

    final counter = find.byKey(const ValueKey('reader_page_counter'));
    double counterOpacity() => tester.widget<AnimatedOpacity>(
          find.ancestor(of: counter, matching: find.byType(AnimatedOpacity)).first,
        ).opacity;

    // Fresh reader: chrome starts hidden so the counter pill is immediately visible.
    expect(counter, findsOneWidget);
    expect(counterOpacity(), 1);
    final backBtn = find.byIcon(Icons.arrow_back_rounded);
    expect(backBtn, findsOneWidget);
    double chromeOpacity() => tester.widget<AnimatedOpacity>(
          find.ancestor(of: backBtn, matching: find.byType(AnimatedOpacity)).first,
        ).opacity;
    expect(chromeOpacity(), 0);

    // Tap anywhere - the full-screen catcher reveals the chrome and hides the pill.
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(counterOpacity(), 0);
    expect(chromeOpacity(), 1);

    // Tap again - chrome fades back OUT and the pill returns as the page indicator.
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1 / 3'), findsOneWidget);
    expect(counterOpacity(), 1);
    expect(chromeOpacity(), 0);
  });

  testWidgets('counter renders in vertical scroll mode too', (tester) async {
    await _pump(tester, mode: ReaderMode.vertical);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const ValueKey('reader_page_counter')), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('reading mode sheet and toggle use the SVG icons',
      (tester) async {
    // Start in vertical mode so the FIRST sheet row (Left to right) is
    // the switching target - the third row can sit below the fold on
    // small test surfaces, and row one is always reachable.
    await _pump(tester, mode: ReaderMode.vertical);

    // The bottom-bar mode toggle renders the current mode's SVG.
    expect(find.byType(ReaderModeIcon), findsOneWidget);
    expect(
      (tester
              .widget<SvgPicture>(find.byType(SvgPicture))
              .bytesLoader as SvgAssetLoader)
          .assetName,
      'assets/logo/SVG_ICONS/Vertical.svg',
    );

    // Reveal chrome first (starts hidden on chapter open), then open the sheet.
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));

    // Open the reading-mode sheet: one SVG per mode row - plus the
    // bottom-bar toggle still alive under the modal route (4 total).
    await tester.tap(find.byType(ReaderModeIcon));
    await tester.pump(const Duration(milliseconds: 400));
    // The sheet entrance starts ticking one frame after the push; without
    // this pump the rows still sit below the screen and taps miss.
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SvgPicture), findsNWidgets(4));
    expect(find.text('Left to right'), findsOneWidget);
    expect(find.text('Right to left'), findsOneWidget);
    expect(find.text('Vertical scroll'), findsOneWidget);

    // Picking Left-to-right applies live; the united sheet STAYS open, so
    // all four SVGs remain (three sheet rows + the bar toggle) and the
    // toggle now renders the LTR SVG.
    await tester.tap(find.text('Left to right'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(SvgPicture), findsNWidgets(4));
    // The bar toggle (first SVG in tree order) flipped to the LTR asset.
    expect(
      (tester
              .widget<SvgPicture>(find.byType(SvgPicture).first)
              .bytesLoader as SvgAssetLoader)
          .assetName,
      'assets/logo/SVG_ICONS/LeftToRight.svg',
    );
  });
}
