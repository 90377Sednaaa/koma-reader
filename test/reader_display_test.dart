import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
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

void main() {
  testWidgets('seeded dim and warmth paint the overlay layers',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'reader_dim': 40,
      'reader_warmth': 50,
    });
    await _pump(tester);

    final dim = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('reader_dim_layer')),
    );
    expect(dim.color.a, moreOrLessEquals(0.4, epsilon: 0.001));

    final warmth = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('reader_warmth_layer')),
    );
    // The warmth slider scales into a subtle tint, never an opaque wash.
    expect(warmth.color.a, moreOrLessEquals(0.15, epsilon: 0.001));
    expect(warmth.color.toARGB32(), 0x26E8912D);
  });

  testWidgets('zero dim and warmth render no overlay layers',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);

    expect(find.byKey(const ValueKey('reader_dim_layer')), findsNothing);
    expect(find.byKey(const ValueKey('reader_warmth_layer')), findsNothing);
  });

  testWidgets('volume keys flip pages when the toggle is on',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_volume_paging': true});
    await _pump(tester);

    // The bottom bar is up during the opening 3s window.
    expect(find.text('1/3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump(); // starts the animated page turn
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('2/3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('volume keys are ignored while the toggle is off',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('volume keys are ignored in vertical scroll mode',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'reader_mode': 'vertical',
      'reader_volume_paging': true,
    });
    await _pump(tester);

    expect(find.text('1/3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump(const Duration(milliseconds: 100));
    // Still page 1, and nothing crashed.
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('display tab persists the volume toggle and dim slider',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);

    // Chrome starts hidden on chapter open; tap center to reveal it first.
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));

    // ONE bottom-bar button opens the united sheet, landing on Mode.
    await tester.tap(find.byType(ReaderModeIcon));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Mode'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);
    expect(find.text('Navigation'), findsOneWidget);

    // Switch to the Navigation tab; the volume keys switch lives there now.
    // Bounded pumps (not pumpAndSettle) because KomaMorphingLoader loops
    // behind the sheet on fake page URLs in tests.
    await tester.tap(find.text('Navigation'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Flip the volume-keys switch - persists immediately.
    await tester.tap(find.text('Volume keys turn pages'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('reader_volume_paging'), isTrue);

    // Switch to the Display tab; the dim slider lives there.
    await tester.tap(find.text('Display'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Drag the DIM slider (scoped to the sheet - the reader's page
    // slider is still in the tree behind the modal route) to the right.
    await tester.drag(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Slider),
      ).first,
      const Offset(200, 0),
    );
    await tester.pump(const Duration(milliseconds: 100));
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('reader_dim'), greaterThan(0));
    expect(find.byKey(const ValueKey('reader_dim_layer')), findsOneWidget);
  });

  testWidgets('floating dock contains previous and next chapter buttons',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);

    expect(find.byKey(const ValueKey('reader_prev_chapter_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader_next_chapter_btn')), findsOneWidget);
  });
}
