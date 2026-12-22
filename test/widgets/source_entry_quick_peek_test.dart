import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/source_entry_rail.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _PeekFakeSource extends ChapterSource {
  bool detailsCalled = false;
  bool chaptersCalled = false;

  @override
  String get id => 'source_alpha';
  @override
  String get name => 'SourceAlpha';
  @override
  String get keyPrefix => 'wc';

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    detailsCalled = true;
    return entry.copyWith(
      description: 'An epic dungeon-crawling story.',
      genres: const ['Action', 'Fantasy'],
      status: 'Ongoing',
    );
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCalled = true;
    return const [
      Chapter(id: 'c1', number: 1, title: 'Chapter 1'),
      Chapter(id: 'c2', number: 2, title: 'Chapter 2'),
    ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://example.com/1.jpg'];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'long-pressing a rail card opens Quick Peek and prefetches details and '
      'chapters', (tester) async {
    final source = _PeekFakeSource();
    final catalog = CatalogProvider(chapterSources: [source]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'solo-1',
      title: 'Solo Hunter',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(
            body: SourceEntryRail(entries: [entry]),
          ),
        ),
      ),
    );

    await tester.longPress(find.text('Solo Hunter'));
    // Explicit pumps, not pumpAndSettle: the cover placeholder drives the
    // shared shimmer ticker, which never lets the frame queue go idle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(source.detailsCalled, isTrue);
    expect(source.chaptersCalled, isTrue);
    expect(find.text('QUICK PEEK'), findsOneWidget);
    expect(find.text('An epic dungeon-crawling story.'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('2 chapters'), findsOneWidget);
    expect(find.text('Open details'), findsOneWidget);
  });
}
