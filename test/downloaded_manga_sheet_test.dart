import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/downloaded_manga_sheet.dart';

class _FakeSource extends ChapterSource {
  @override
  String get id => 'sample_ext';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'se';
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async => const [];
  @override
  Future<SourceFeedPage> discover({int page = 1, SourceFeed feed = SourceFeed.latest, Map<String, dynamic> extraParams = const {}}) async => const SourceFeedPage.empty();
}

class _MemRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) => const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) => const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async => const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(String uid, String trackerId, int mangaId) async {}
}

void main() {
  late Directory root;
  late DownloadStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('downloaded_sheet_test');
    store = DownloadStore();
    await store.load();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<DownloadService> createService({bool withDownloads = true}) async {
    if (withDownloads) {
      await store.recordTitle('seS1',
          sourceId: 'sample_ext', sourceKey: 'S1', title: 'Chainsaw Man', coverUrl: '');
      await store.recordChapter('seS1', 'c1',
          label: 'Ch. 1', number: 1.0, pages: ['https://example.com/p0.jpg'], bytes: 1024 * 1024);
      await store.recordChapter('seS1', 'c2',
          label: 'Ch. 2', number: 2.0, pages: ['https://example.com/p1.jpg'], bytes: 1024 * 1024);
    }
    return DownloadService(
      store: store,
      root: root,
      sources: [_FakeSource()],
      fetcher: (url, headers) async => Uint8List.fromList(List.filled(10, 1)),
    );
  }

  testWidgets('DownloadedMangaSheet displays downloaded title and responds to tap', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = await createService();
    Object? pushedArgument;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: MaterialApp(
          onGenerateRoute: (settings) {
            if (settings.name == '/detail') {
              pushedArgument = settings.arguments;
              return MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Detail Screen')));
            }
            return null;
          },
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDownloadedMangaSheet(context),
                child: const Text('Open Sheet'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Sheet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Downloaded manga'), findsAtLeastNWidgets(1));
    expect(find.text('Chainsaw Man'), findsOneWidget);
    expect(find.text('2 chapters • 2.0 MB'), findsAtLeastNWidgets(1));

    // Tap the manga row
    await tester.tap(find.text('Chainsaw Man'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(pushedArgument, isA<SourceEntry>());
    final entry = pushedArgument as SourceEntry;
    expect(entry.title, 'Chainsaw Man');
    expect(entry.key, 'S1');
    expect(find.text('Detail Screen'), findsOneWidget);

    service.dispose();
  });

  testWidgets('Downloaded manga tile appears in ProfileScreen and opens sheet', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = await createService();
    final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(), localProgress: LocalProgressStore());

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<CatalogProvider>(
            create: (_) => CatalogProvider(chapterSources: [_FakeSource()]),
          ),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Data & storage'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Downloaded manga'), findsOneWidget);
    expect(find.text('1 series • 2 chapters (2.0 MB)'), findsOneWidget);

    await tester.ensureVisible(find.text('Downloaded manga'));
    await tester.pump();
    await tester.tap(find.text('Downloaded manga'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Chainsaw Man'), findsOneWidget);
    service.dispose();
  });

  testWidgets('LibraryScreen omits redundant Downloaded manga icon pill beside Sort & filter', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = await createService();
    final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(), localProgress: LocalProgressStore());
    final tracker = TrackerProvider(
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(home: Scaffold(body: LibraryScreen())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byTooltip('Downloaded manga'), findsNothing);
    expect(find.byTooltip('Filter, sort & display'), findsOneWidget);

    service.dispose();
  });

  testWidgets('Clear all downloads button and confirmation dialog use constant danger red', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = await createService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDownloadedMangaSheet(context),
                child: const Text('Open Sheet'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Sheet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final clearBtnFinder = find.widgetWithText(FilledButton, 'Clear all downloads');
    expect(clearBtnFinder, findsOneWidget);

    final clearBtn = tester.widget<FilledButton>(clearBtnFinder);
    final bgColor = clearBtn.style?.backgroundColor?.resolve({});
    expect(bgColor, const Color(0xFFFF5370));

    // Tap clear all downloads to show dialog
    await tester.tap(clearBtnFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Delete all downloads?'), findsOneWidget);
    final deleteConfirmFinder = find.widgetWithText(FilledButton, 'Delete all');
    expect(deleteConfirmFinder, findsOneWidget);

    final deleteConfirmBtn = tester.widget<FilledButton>(deleteConfirmFinder);
    final bg = deleteConfirmBtn.style?.backgroundColor?.resolve({});
    final fg = deleteConfirmBtn.style?.foregroundColor?.resolve({});
    expect(bg, const Color(0xFFFF5370));
    expect(fg, Colors.white);

    service.dispose();
  });
}
