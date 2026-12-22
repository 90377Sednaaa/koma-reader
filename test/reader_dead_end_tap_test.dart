import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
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

/// A single one-page chapter: both gallery ends render dead-end tiles, so
/// each side's 'Back to details' pill is reachable without chapter swaps.
class _SingleChapterSource extends ChapterSource {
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
        Chapter(
            id: 'c1',
            number: 1,
            title: 'Chapter 1',
            publishedAt: DateTime(2025, 2, 6, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://example.com/p0.jpg'];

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

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ReaderScreen(
                    source: _SingleChapterSource(), entry: _entry),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  ));

  await tester.tap(find.text('open'));
  await tester.pump();
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('dead-end Back to details pill pops the reader (forward)',
      (tester) async {
    await _pump(tester);

    // Swipe one page forward onto the dead-end tile.
    await tester.drag(find.byType(MangaPagedViewer), const Offset(-500, 0));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('NO MORE CHAPTERS'), findsOneWidget);

    // The pill sits on screen; the catcher must route the tap to pop.
    await tester.tap(find.text('Back to Details'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ReaderScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('dead-end Back to details pill pops the reader (backward)',
      (tester) async {
    await _pump(tester);

    // Drag > 60% past drag slop on the 800px viewport to clear Mihon's
    // asymmetric backward snap threshold cleanly.
    await tester.drag(find.byType(MangaPagedViewer), const Offset(560, 0));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('START OF BOOK'), findsOneWidget);

    await tester.tap(find.text('Back to Details'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ReaderScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('tap on the dead-end tile away from the pill keeps the reader',
      (tester) async {
    await _pump(tester);

    await tester.drag(find.byType(MangaPagedViewer), const Offset(-500, 0));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // High on the tile (outside the centred pill): chrome toggle, no pop.
    await tester.tapAt(const Offset(400, 200));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ReaderScreen), findsOneWidget);
  });
}
