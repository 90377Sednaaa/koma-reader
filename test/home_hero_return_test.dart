import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home/home_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/widgets/cover_hero.dart';
import 'package:koma/widgets/cover_image.dart';

class _FakeSource extends ChapterSource {
  _FakeSource(this.id);
  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => '$id:';

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.trending,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      SourceFeedPage(entries: [
        SourceEntry(
          sourceId: id,
          key: 'test-key',
          title: 'Black Clover',
          coverUrl: 'https://example.com/cover.jpg',
        ),
      ], hasMore: false);
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Returning to Home after reading preserves covers across Continue and Rails',
      (tester) async {
    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    final testEntry = SourceEntry(
      sourceId: 'sample_ext',
      key: 'test-key',
      title: 'Black Clover',
      coverUrl: 'https://example.com/cover.jpg',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider(create: (_) => UpdatesProvider()),
        ],
        child: MaterialApp(
          onGenerateRoute: (settings) {
            if (settings.name == '/detail') {
              final args = settings.arguments as DetailArgs?;
              return MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: Column(
                    children: [
                      CoverHero(
                        tag: args?.heroTag ?? 'fallback',
                        borderRadius: 18,
                        child: const SizedBox(
                            width: 128,
                            height: 186,
                            child: Text('Detail Header')),
                      ),
                      ElevatedButton(
                        onPressed: () async {
                          // Simulate reader saving progress
                          await bookmarks.saveProgress(
                            manga: Manga(
                                id: 0,
                                title: testEntry.title,
                                coverUrl: testEntry.coverUrl),
                            keyOverride: Bookmark.keyFor(
                                prefix: 'sample_ext:', key: testEntry.key),
                            sourceId: testEntry.sourceId,
                            sourceKey: testEntry.key,
                            chapterId: 'ch-1',
                            chapterLabel: 'Ch. 1',
                            chapterIndex: 0,
                            page: 5,
                            totalPages: 20,
                          );
                        },
                        child: const Text('Read & Save'),
                      ),
                    ],
                  ),
                ),
              );
            }
            return MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: HomeScreen()),
            );
          },
        ),
      ),
    );

    // Verify initial Home state
    expect(find.byType(HomeScreen), findsOneWidget);

    // Simulate navigating to Detail with section: 'home-latest'
    final latestTag = coverHeroTag(
      sourceId: testEntry.sourceId,
      key: testEntry.key,
      section: 'home-latest',
    );
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.pushNamed('/detail',
        arguments: DetailArgs(entry: testEntry, heroTag: latestTag));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Detail Header'), findsOneWidget);

    // Save progress in reader
    await tester.tap(find.text('Read & Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Pop back to Home
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // Verify Home has rendered cleanly
    expect(find.byType(HomeScreen), findsOneWidget);
    // Continue reading rail now contains the title
    expect(find.text('Continue Reading'), findsOneWidget);
    expect(find.text('Black Clover'), findsWidgets);

    // Verify CoverImage is mounted inside CoverHero on Continue reading card
    expect(find.byType(CoverImage), findsWidgets);
  });
}
