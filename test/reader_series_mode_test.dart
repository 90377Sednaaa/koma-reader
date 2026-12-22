import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/reader_prefs_store.dart';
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

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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

/// The bottom-bar mode toggle's current SVG identifies the active mode.
/// The sheet (when open) adds more SVGs AFTER the chrome in tree order, so
/// the first match is always the bar toggle.
String _toggleAsset(WidgetTester tester) =>
    (tester.widget<SvgPicture>(find.byType(SvgPicture).first).bytesLoader
            as SvgAssetLoader)
        .assetName;

Future<void> _openModeSheet(WidgetTester tester) async {
  // Chrome starts hidden on chapter open; tap center to reveal it first.
  await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byType(ReaderModeIcon));
  await tester.pump(const Duration(milliseconds: 400));
  // The sheet entrance starts ticking one frame after the push; without
  // this pump the rows still sit below the screen and taps miss.
  await tester.pump(const Duration(milliseconds: 300));
}

/// Pumps past the sheet's in-place rebuild after a live mode change (the
/// united Mode/Display sheet no longer pops on pick).
Future<void> _settleSheetRefresh(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('a series override wins over the global default',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'reader_mode': 'rtl',
      'reader_series_modes': '{"mdS1":"vertical"}',
    });
    await _pump(tester);

    expect(_toggleAsset(tester), 'assets/logo/SVG_ICONS/Vertical.svg');
  });

  testWidgets('a series without an override follows the global default',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'rtl'});
    await _pump(tester);

    expect(_toggleAsset(tester), 'assets/logo/SVG_ICONS/RightToLeft.svg');
  });

  testWidgets('picking a mode remembers it for this series only',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
    await _pump(tester);

    await _openModeSheet(tester);
    await tester.tap(find.text('Vertical scroll'));
    await _settleSheetRefresh(tester);

    // The sheet stays open (live mode switching); the toggle behind it
    // flipped to vertical...
    expect(find.text('Mode'), findsOneWidget);
    expect(_toggleAsset(tester), 'assets/logo/SVG_ICONS/Vertical.svg');
    // ...the override landed under this series' key...
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ReaderPrefsStore.storageKey),
        '{"mdS1":"vertical"}');
    // ...and the global default is untouched.
    expect(prefs.getString('reader_mode'), 'ltr');
  });

  testWidgets('reset to default restores the global default and clears the '
      'override', (tester) async {
    SharedPreferences.setMockInitialValues({
      'reader_mode': 'ltr',
      'reader_series_modes': '{"mdS1":"vertical"}',
    });
    await _pump(tester);
    expect(_toggleAsset(tester), 'assets/logo/SVG_ICONS/Vertical.svg');

    await _openModeSheet(tester);
    expect(find.text('Reset to default'), findsOneWidget);
    await tester.tap(find.text('Reset to default'));
    await _settleSheetRefresh(tester);

    // The override row re-renders away in place and the toggle returns to
    // the global default (ltr).
    expect(find.text('Reset to default'), findsNothing);
    expect(_toggleAsset(tester), 'assets/logo/SVG_ICONS/LeftToRight.svg');
    // ...and the override map is empty.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ReaderPrefsStore.storageKey), '{}');
  });

  testWidgets('no reset row while the series follows the default',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'rtl'});
    await _pump(tester);

    await _openModeSheet(tester);
    expect(find.text('Reset to default'), findsNothing);
  });

  testWidgets('entry format manhwa defaults to vertical mode when no override set',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const manhwaEntry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'Soloist',
      coverUrl: '',
      format: 'manhwa',
    );
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(source: _PageSource(), entry: manhwaEntry),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(_toggleAsset(tester), 'assets/logo/SVG_ICONS/Vertical.svg');
  });
}
