import 'package:material_ui/material_ui.dart';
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

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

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
        Chapter(id: 'c1', number: 1.0, title: 'Chapter 1'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 1; i <= 4; i++) 'https://example.com/p$i.jpg',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

Future<void> _pumpReader(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
  final bookmarks = BookmarkProvider(
    uid: 'u',
    store: _FakeFirestore(),
    localProgress: LocalProgressStore(),
  );
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
    ],
    child: MaterialApp(
      home: ReaderScreen(
        entry: const SourceEntry(
          sourceId: 'source_beta',
          key: 'title-1',
          title: 'Test Title',
          coverUrl: '',
        ),
        source: _PageSource(),
      ),
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('single canvas tap toggles overlay after debounce delay',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Wait for initial overlay to auto-hide after 3 seconds
    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse,
        reason: 'overlay should auto-hide after initial display');

    final center = tester.getCenter(find.byType(ListView));
    await tester.tapAt(center);
    // At 150ms the 250ms double-tap confirmation window is still pending.
    await tester.pump(const Duration(milliseconds: 150));
    expect(state.debugOverlayVisible, isFalse,
        reason: 'overlay should not toggle immediately before debounce window');

    // Advance beyond the 250ms window.
    await tester.pump(const Duration(milliseconds: 150));
    expect(state.debugOverlayVisible, isTrue,
        reason: 'overlay should toggle once debounce timer fires');
  });

  testWidgets('single canvas tap reveals the chrome within one short debounce',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse);

    final center = tester.getCenter(find.byType(ListView));
    await tester.tapAt(center);
    // State flips after Flutter's 300ms kDoubleTapTimeout window.
    await tester.pump(const Duration(milliseconds: 320));
    expect(state.debugOverlayVisible, isTrue);
  });

  testWidgets(
      'double tap zooms vertical strip without toggling overlay (no flashing)',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Wait for initial overlay to auto-hide after 3 seconds
    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse);
    expect(state.verticalZoom, 1.0);

    final center = tester.getCenter(find.byType(ListView));
    // Tap 1
    await tester.tapAt(center);
    // Realistic human double-tap gap of 160ms
    await tester.pump(const Duration(milliseconds: 160));
    // During double-tap gap, overlay must NOT have toggled to true!
    expect(state.debugOverlayVisible, isFalse,
        reason: 'overlay must not flash visible during double tap');

    // Tap 2 (double tap)
    await tester.tapAt(center);
    // Pump animation for zoom
    await tester.pump(const Duration(milliseconds: 300));

    expect(state.verticalZoom, greaterThan(1.0),
        reason: 'double tap must zoom');
    expect(state.debugOverlayVisible, isFalse,
        reason: 'overlay must remain hidden when zooming via double-tap');
  });

  testWidgets(
      'single canvas tap in RTL/LTR mode toggles overlay after debounce delay',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'rtl'});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-1',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _PageSource(),
        ),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Wait for initial overlay to auto-hide after 3 seconds
    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse);

    final center = tester.getCenter(find.byType(PageView));
    await tester.tapAt(center);
    // Before the debounce window (150ms), overlay must not toggle yet
    // (allowing double-tap zoom).
    await tester.pump(const Duration(milliseconds: 150));
    expect(state.debugOverlayVisible, isFalse);

    // Once the 250ms window expires, the overlay toggles.
    await tester.pump(const Duration(milliseconds: 150));
    expect(state.debugOverlayVisible, isTrue,
        reason: 'RTL/LTR overlay should toggle after debounce delay');
  });
}
