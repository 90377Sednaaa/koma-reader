import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/migration/migration_sheet.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';

class _FakeFirestoreService extends BookmarkStore {
  final Map<String, Bookmark> store = {};
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    store[bookmark.key] = bookmark;
  }
  @override
  Future<void> deleteBookmark(String key) async {
    store.remove(key);
  }
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
}

class _FakeLocalProgressStore implements LocalProgressStore {
  final Map<String, Bookmark> backing = {};
  @override Future<void> load() async {}
  @override Bookmark? get(String key) => backing[key];
  @override List<Bookmark> entries() => backing.values.toList();
  @override Future<void> upsert(Bookmark bookmark) async { backing[bookmark.key] = bookmark; }
  @override Future<void> remove(String key) async { backing.remove(key); }
  @override Future<void> clear() async { backing.clear(); }
}

class _FakeCloudflareMihonService extends MihonExtensionService {
  @override
  Future<Map<String, dynamic>> search(
    String sourceId,
    String query, {
    int page = 1,
    List<Map<String, dynamic>> filters = const [],
  }) async =>
      const {
        'entries': [],
        'hasMore': false,
        'error': 'Blocked by Cloudflare — solve challenge to continue',
      };
}

class _FakeSource extends ChapterSource {
  _FakeSource({required this.id, required this.name, this.results = const []});
  @override final String id;
  @override final String name;
  final List<SourceEntry> results;
  @override String get keyPrefix => id.substring(0, 2);
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async => results;
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [
    Chapter(id: 'c1', number: 1.0, title: 'Ch 1'),
  ];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AniListApiClient.resetSharedForTest();
  });

  testWidgets('MigrationSheet renders destination source chips and candidate list', (tester) async {
    final srcKatana = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final srcWeeb = _FakeSource(
      id: 'source_alpha',
      name: 'SourceAlpha',
      results: const [
        SourceEntry(
          sourceId: 'source_alpha',
          key: '01J76XY',
          title: 'Weeb Title',
          coverUrl: '',
        ),
      ],
    );

    final catalog = CatalogProvider(chapterSources: [srcKatana, srcWeeb]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );

    final origin = const SourceEntry(
      sourceId: 'source_gamma',
      key: 'mk_item',
      title: 'Katana Title',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMigrationSheet(
                  context: ctx,
                  originEntry: origin,
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    expect(find.text('Migrate from SourceGamma'), findsOneWidget);
    expect(find.text('SourceAlpha'), findsOneWidget);

    // Tap target source chip to search
    await tester.tap(find.text('SourceAlpha'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Weeb Title'), findsOneWidget);
  });

  testWidgets('selecting candidate shows confirmation card and commits migration', (tester) async {
    final srcKatana = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final srcWeeb = _FakeSource(
      id: 'source_alpha',
      name: 'SourceAlpha',
      results: const [
        SourceEntry(
          sourceId: 'source_alpha',
          key: '01J76XY',
          title: 'Weeb Title',
          coverUrl: '',
        ),
      ],
    );

    final catalog = CatalogProvider(chapterSources: [srcKatana, srcWeeb]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );

    final originBookmark = Bookmark(
      key: 'mk_item',
      title: 'Katana Title',
      sourceId: 'source_gamma',
      sourceKey: 'mk_item',
      completedChapterIds: ['c1'],
    );
    await bookmarks.toggleEntry(
      key: originBookmark.key,
      sourceId: originBookmark.sourceId,
      sourceKey: originBookmark.sourceKey,
      title: originBookmark.title,
      coverUrl: '',
    );

    final origin = const SourceEntry(
      sourceId: 'source_gamma',
      key: 'mk_item',
      title: 'Katana Title',
      coverUrl: '',
    );

    Bookmark? migratedBookmark;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMigrationSheet(
                  context: ctx,
                  originEntry: origin,
                  originBookmark: originBookmark,
                  sourceChapters: const [
                    Chapter(id: 'c1', number: 1.0, title: 'Ch 1'),
                  ],
                  onMigrated: (b, _) => migratedBookmark = b,
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('SourceAlpha'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Tap candidate
    await tester.tap(find.text('Weeb Title'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Confirm card should appear
    expect(find.text('Remove original from library'), findsOneWidget);
    expect(find.text('Confirm Migration'), findsOneWidget);

    // Tap Confirm Migration
    await tester.tap(find.text('Confirm Migration'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(migratedBookmark, isNotNull);
    expect(migratedBookmark!.key, 'so01J76XY');
    expect(bookmarks.isBookmarkedKey('so01J76XY'), isTrue);
    expect(bookmarks.isBookmarkedKey('mk_item'), isFalse);
  });

  testWidgets('sequential migration shows queue position and advances on Skip', (tester) async {
    final srcKatana = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final srcWeeb = _FakeSource(id: 'source_alpha', name: 'SourceAlpha');
    final catalog = CatalogProvider(chapterSources: [srcKatana, srcWeeb]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );

    final item1 = const MigrationTargetItem(
      originEntry: SourceEntry(
        sourceId: 'source_gamma',
        key: 'mk_1',
        title: 'Title One',
        coverUrl: '',
      ),
    );
    final item2 = const MigrationTargetItem(
      originEntry: SourceEntry(
        sourceId: 'source_gamma',
        key: 'mk_2',
        title: 'Title Two',
        coverUrl: '',
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMigrationSheet(
                  context: ctx,
                  items: [item1, item2],
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    // Verify item 1 is showing with queue indicator
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Title One'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);

    // Tap Skip
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();

    // Verify it advanced to item 2
    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('Title Two'), findsOneWidget);
  });

  testWidgets('selected candidate uses scoped container decoration and confirmation card has clean border', (tester) async {
    final srcKatana = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final srcWeeb = _FakeSource(
      id: 'source_alpha',
      name: 'SourceAlpha',
      results: const [
        SourceEntry(
          sourceId: 'source_alpha',
          key: '01J76XY',
          title: 'Weeb Title',
          coverUrl: '',
        ),
      ],
    );

    final catalog = CatalogProvider(chapterSources: [srcKatana, srcWeeb]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );

    final originBookmark = Bookmark(
      key: 'mk_item',
      title: 'Katana Title',
      sourceId: 'source_gamma',
      sourceKey: 'mk_item',
      completedChapterIds: ['c1'],
    );

    final origin = const SourceEntry(
      sourceId: 'source_gamma',
      key: 'mk_item',
      title: 'Katana Title',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMigrationSheet(
                  context: ctx,
                  originEntry: origin,
                  originBookmark: originBookmark,
                  sourceChapters: const [
                    Chapter(id: 'c1', number: 1.0, title: 'Ch 1'),
                  ],
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('SourceAlpha'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Tap candidate
    await tester.tap(find.text('Weeb Title'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Verify candidate ListTile does not use selectedTileColor (which leaks to ancestor Material)
    final listTile = tester.widget<ListTile>(find.byType(ListTile).first);
    expect(listTile.selectedTileColor, isNull);

    // Verify the candidate is wrapped in a Material with scoped color & shape
    final materialFinder = find.ancestor(
      of: find.byType(ListTile).first,
      matching: find.byType(Material),
    );
    expect(materialFinder, findsWidgets);
    final candidateMaterial = tester.widget<Material>(materialFinder.first);
    expect(candidateMaterial.color, isNotNull);
    expect(candidateMaterial.color, isNot(equals(Colors.transparent)));

    // Verify confirmation card is wrapped in a top Padding with single styled Material
    final confirmFinder = find.ancestor(
      of: find.text('Remove original from library'),
      matching: find.byType(Material),
    );
    expect(confirmFinder, findsWidgets);
    final confirmMaterial = tester.widget<Material>(confirmFinder.first);
    expect(confirmMaterial.shape, isA<RoundedRectangleBorder>());
    final border = (confirmMaterial.shape as RoundedRectangleBorder).side;
    expect(border.color, isNotNull);
    expect(border.color, isNot(equals(Colors.transparent)));
  });

  testWidgets('MigrationSheet surfaces Cloudflare error and Solve challenge action', (tester) async {
    final srcWeeb = _FakeSource(id: 'source_alpha', name: 'SourceAlpha');
    final srcMangaFire = MihonSourceAdapter(
      sourceId: '9999',
      sourceName: 'MangaFire',
      baseUrl: 'https://mangafire.to',
      service: _FakeCloudflareMihonService(),
    );
    final catalog = CatalogProvider(chapterSources: [srcWeeb, srcMangaFire]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );

    const origin = SourceEntry(
      sourceId: 'source_alpha',
      key: 'wc_item',
      title: 'Solo Leveling',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMigrationSheet(
                  context: ctx,
                  originEntry: origin,
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('MangaFire'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('Cloudflare'), findsOneWidget);
    expect(find.text('Solve challenge'), findsOneWidget);
  });

  testWidgets(
      'MigrationSheet still shows Confirm Migration when origin source chapters fail',
      (tester) async {
    final brokenOrigin = _BrokenChaptersSource(
      id: 'source_broken',
      name: 'BrokenSource',
    );
    final workingTarget = _FakeSource(
      id: 'source_alpha',
      name: 'SourceAlpha',
      results: const [
        SourceEntry(
          sourceId: 'source_alpha',
          key: '01J76XY',
          title: 'Working Target Title',
          coverUrl: '',
        ),
      ],
    );

    final catalog = CatalogProvider(
      chapterSources: [brokenOrigin, workingTarget],
    );
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );

    const origin = SourceEntry(
      sourceId: 'source_broken',
      key: 'bk_1',
      title: 'Working Title',
      coverUrl: '',
    );

    Bookmark? migrated;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showMigrationSheet(
                  context: ctx,
                  originEntry: origin,
                  onMigrated: (b, _) => migrated = b,
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('SourceAlpha'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Working Target Title'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Confirm Migration'), findsOneWidget);

    await tester.tap(find.text('Confirm Migration'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(migrated, isNotNull);
    expect(migrated!.sourceId, 'source_alpha');
  });
}

class _BrokenChaptersSource extends _FakeSource {
  _BrokenChaptersSource({required super.id, required super.name});

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    throw Exception('IOException: origin source broken');
  }
}
