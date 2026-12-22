import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/anilist/anilist_queries.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async =>
      const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(String uid, String trackerId, int mediaId) async {}
}

class _StubSource extends ChapterSource {
  _StubSource({required this.entry});

  final SourceEntry entry;

  @override
  String get id => 'stub';

  @override
  String get name => 'StubSource';

  @override
  String get keyPrefix => 'st';

  @override
  Future<List<SourceEntry>> search(String query,
          {Map<String, dynamic> extraParams = const {}}) async =>
      [entry];

  @override
  Future<SourceEntry> details(SourceEntry e) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => [
        Chapter(
          id: 'ch1',
          number: 1,
          title: 'Chapter 1',
          publishedAt: DateTime(2026, 11, 20),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      const ['https://example.com/1.png'];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MangaMetadataService.resetInstanceForTesting();
  });

  test('AniList rich media query sorts staff by RELEVANCE and ID', () {
    expect(
      anilistMediaSearchRichQuery,
      contains('staff(sort: [RELEVANCE, ID], perPage: 10)'),
    );
    expect(
      anilistMediaByIdQuery,
      contains('staff(sort: [RELEVANCE, ID], perPage: 10)'),
    );
  });

  test('UnifiedMangaMetadata separates Story and Art and excludes translators/editors',
      () {
    final meta = UnifiedMangaMetadata.fromAniListJson({
      'id': 42,
      'title': {'english': 'Test Manga', 'romaji': 'Test Manga'},
      'coverImage': {'large': ''},
      'staff': {
        'edges': [
          {
            'role': 'Translator',
            'node': {'name': {'full': 'Jane Translator'}},
          },
          {
            'role': 'Lettering',
            'node': {'name': {'full': 'Bob Letterer'}},
          },
          {
            'role': 'Editor',
            'node': {'name': {'full': 'Eve Editor'}},
          },
          {
            'role': 'Story',
            'node': {'name': {'full': 'HARUKA Touko'}},
          },
          {
            'role': 'Art',
            'node': {'name': {'full': 'SAWAMURA Akira'}},
          },
        ],
      },
    });

    expect(meta.authors, ['HARUKA Touko']);
    expect(meta.artists, ['SAWAMURA Akira']);

    final solo = UnifiedMangaMetadata.fromAniListJson({
      'id': 43,
      'title': {'english': 'Solo Manga', 'romaji': 'Solo Manga'},
      'coverImage': {'large': ''},
      'staff': {
        'edges': [
          {
            'role': 'Story & Art',
            'node': {'name': {'full': 'Azuma Kiyohiko'}},
          },
          {
            'role': 'Translator (English)',
            'node': {'name': {'full': 'Someone Else'}},
          },
        ],
      },
    });

    expect(solo.authors, ['Azuma Kiyohiko']);
    expect(solo.artists, ['Azuma Kiyohiko']);
  });

  testWidgets(
      'Title Details shows separate Story and Art rows, borderless FAB, and deletes downloaded chapter via checkmark popup',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('koma_detail_polish_');
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (_) async => tempDir.path);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathChannel, null);
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    const entry = SourceEntry(
      sourceId: 'stub',
      key: 's1',
      title: 'Elf Daughter',
      coverUrl: '',
      description: 'A story about an elf.',
      authors: ['HARUKA Touko'],
      artists: ['SAWAMURA Akira'],
      genres: ['Fantasy'],
      status: 'Ongoing',
    );
    final source = _StubSource(entry: entry);
    final catalog = CatalogProvider(chapterSources: [source]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final tracker = TrackerProvider(
      uid: 'u1',
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    final store = DownloadStore();
    await store.load();
    await store.recordTitle(
      'sts1',
      title: 'Elf Daughter',
      coverUrl: '',
      sourceId: 'stub',
      sourceKey: 's1',
    );
    await store.recordChapter(
      'sts1',
      'ch1',
      label: 'Ch. 1',
      number: 1,
      pages: ['1.png'],
      bytes: 128,
    );
    final downloads = DownloadService(
      store: store,
      root: tempDir,
      sources: [source],
      fetcher: (_, _) async => Uint8List.fromList([1, 2, 3]),
    );
    addTearDown(downloads.dispose);

    // Prevent network metadata lookups during the widget test.
    MangaMetadataService.instanceForTesting = MangaMetadataService(
      resolveRemote: (_) async => const [],
      resolveRemoteById: (_) async => null,
    );
    await MangaMetadataService.instance.updateCached(entry);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MangaDetailScreen(),
                    settings: const RouteSettings(
                      arguments: DetailArgs(entry: entry),
                    ),
                  ),
                );
              });
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Separate Story and Art rows are shown.
    expect(find.text('Story'), findsOneWidget);
    expect(find.text('HARUKA Touko'), findsOneWidget);
    expect(find.text('Art'), findsOneWidget);
    expect(find.text('SAWAMURA Akira'), findsOneWidget);

    // Floating Continue/Start FAB has no white outline border.
    final fabMaterial = tester.widget<Material>(
      find.descendant(
        of: find.byKey(const Key('detail_continue_fab')),
        matching: find.byType(Material),
      ),
    );
    final shape = fabMaterial.shape as RoundedRectangleBorder;
    expect(shape.side, BorderSide.none);

    // Chapter row shows the downloaded checkmark; tapping it opens the Delete popup.
    final checkFinder = find.byTooltip('Downloaded chapter options');
    expect(checkFinder, findsOneWidget);
    await tester.ensureVisible(checkFinder);
    await tester.pump();
    await tester.tap(checkFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Delete'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 300));
    // Flush toast timer so no pending timers remain at tearDown.
    await tester.pump(const Duration(seconds: 4));

    expect(store.isDownloaded('sts1', 'ch1'), isFalse);
  });

  testWidgets(
      'Title Details merges identical Story and Art into a single Story & Art row',
      (tester) async {
    const entry = SourceEntry(
      sourceId: 'stub',
      key: 's2',
      title: 'Yotsuba&!',
      coverUrl: '',
      description: 'Slice of life.',
      authors: ['Azuma Kiyohiko'],
      artists: ['AZUMA Kiyohiko'],
      genres: ['Comedy'],
      status: 'Ongoing',
    );
    final source = _StubSource(entry: entry);
    final catalog = CatalogProvider(chapterSources: [source]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final tracker = TrackerProvider(
      uid: 'u1',
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    final tempDir = Directory.systemTemp.createTempSync('koma_detail_solo_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final store = DownloadStore();
    await store.load();
    final downloads = DownloadService(
      store: store,
      root: tempDir,
      sources: [source],
      fetcher: (_, _) async => Uint8List.fromList([1, 2, 3]),
    );
    addTearDown(downloads.dispose);

    MangaMetadataService.instanceForTesting = MangaMetadataService(
      resolveRemote: (_) async => const [],
      resolveRemoteById: (_) async => null,
    );
    await MangaMetadataService.instance.updateCached(entry);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MangaDetailScreen(),
                    settings: const RouteSettings(
                      arguments: DetailArgs(entry: entry),
                    ),
                  ),
                );
              });
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Story & Art'), findsOneWidget);
    expect(find.text('Azuma Kiyohiko'), findsOneWidget);
    expect(find.text('Story'), findsNothing);
    expect(find.text('Art'), findsNothing);
  });
}
