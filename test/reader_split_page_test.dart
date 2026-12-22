import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/screens/reader/stacked_page_provider.dart';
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

/// A chapter whose pages were uploaded as stacked chunks: page 1 is a
/// head chunk plus a remainder chunk, page 2 is a single image.
class _SplitPageSource extends ChapterSource {
  @override
  String get id => 'source_delta';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'mkak';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1, title: 'Chapter 1'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/c1-0.webp',
        'https://example.com/c1-1.webp',
        'https://example.com/c1-2.webp',
      ];

  @override
  Future<List<List<String>>> pageImages(Chapter chapter) async => [
        [
          'https://example.com/c1-0.webp',
          'https://example.com/c1-1.webp',
        ],
        ['https://example.com/c1-2.webp'],
      ];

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

const _entry = SourceEntry(
    sourceId: 'source_delta', key: 'S1', title: 'Split', coverUrl: '');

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
      home: ReaderScreen(source: _SplitPageSource(), entry: _entry),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('split chunks count as ONE page', (tester) async {
    await _pump(tester);

    // Three chunk urls, but only two logical pages.
    expect(find.text('1 / 2'), findsOneWidget);
  });

  testWidgets('a split page renders through the stacked provider',
      (tester) async {
    await _pump(tester);

    final providers = tester
        .widgetList<MangaPageCanvas>(find.byType(MangaPageCanvas))
        .map((view) => view.imageProvider)
        .whereType<StackedPageImageProvider>();
    expect(providers, isNotEmpty);
    expect(providers.first.urls, [
      'https://example.com/c1-0.webp',
      'https://example.com/c1-1.webp',
    ]);
  });
}
