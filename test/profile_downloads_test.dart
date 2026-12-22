import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/widgets/koma_vector_logo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

late Directory _root;

Future<void> _pump(
  WidgetTester tester, {
  DownloadService? service,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>(
        create: (_) => BookmarkProvider(
            store: BookmarkStore.inMemory(),
            localProgress: LocalProgressStore()),
      ),
      ChangeNotifierProvider<CatalogProvider>(
        create: (_) => CatalogProvider(chapterSources: [_FakeSource()]),
      ),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
      ),
      if (service != null)
        ChangeNotifierProvider<DownloadService>.value(value: service),
    ],
    child: const MaterialApp(home: ProfileScreen()),
  ));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _root = await Directory.systemTemp.createTemp('profile_dl_test');
  });

  tearDown(() async {
    if (await _root.exists()) await _root.delete(recursive: true);
  });

  Future<DownloadService> serviceWithChapters(int n) async {
    final store = DownloadStore();
    await store.load();
    await store.recordTitle('seS1',
        sourceId: 'sample_ext', title: 'One Piece', coverUrl: '');
    for (var i = 1; i <= n; i++) {
      await store.recordChapter('seS1', 'c$i',
          label: 'Ch. $i',
          number: i.toDouble(),
          pages: ['https://img.example.com/p0.jpg'],
          bytes: 400 * 1024);
    }
    return DownloadService(
      store: store,
      root: _root,
      sources: [_FakeSource()],
      fetcher: (url, headers) async =>
          Uint8List.fromList(List.filled(10, 1)),
    );
  }

  Future<void> openDataStorage(WidgetTester tester) async {
    await tester.tap(find.text('Data & storage'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  testWidgets('Downloaded manga tile reports series, chapter count, and size', (tester) async {
    final service = await serviceWithChapters(3);
    await _pump(tester, service: service);
    await openDataStorage(tester);

    expect(find.text('Offline storage'), findsNothing);
    expect(find.text('Downloaded manga'), findsOneWidget);
    expect(find.text('1 series • 3 chapters (1.2 MB)'), findsOneWidget);
    service.dispose();
  });

  testWidgets('Downloaded manga tile says No downloaded manga on an empty registry',
      (tester) async {
    final service = await serviceWithChapters(0);
    await _pump(tester, service: service);
    await openDataStorage(tester);

    expect(find.text('Offline storage'), findsNothing);
    expect(find.text('Downloaded manga'), findsOneWidget);
    expect(find.text('No downloaded manga'), findsOneWidget);
    service.dispose();
  });

  testWidgets('tapping Downloaded manga opens sheet where clearing all clears downloads', (tester) async {
    final service = await serviceWithChapters(2);
    await _pump(tester, service: service);
    await openDataStorage(tester);

    await tester.ensureVisible(find.text('Downloaded manga'));
    await tester.pump();
    await tester.tap(find.text('Downloaded manga'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Clear all downloads'), findsOneWidget);

    await tester.tap(find.text('Clear all downloads'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Delete all downloads?'), findsOneWidget);
    await tester.tap(find.text('Delete all'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(service.store.totalChapterCount, 0);
    service.dispose();
  });

  testWidgets('the downloads section is absent without a download service',
      (tester) async {
    await _pump(tester);
    expect(find.text('Download queue'), findsNothing);
    await openDataStorage(tester);
    expect(find.text('Offline storage'), findsNothing);
    expect(find.text('Downloaded manga'), findsNothing);
  });

  testWidgets('ProfileScreen shows Koma SVG mark without wordmark and omits Sign out button', (tester) async {
    final service = await serviceWithChapters(0);
    await _pump(tester, service: service);

    final logo = tester.widget<KomaVectorLogo>(find.byType(KomaVectorLogo));
    expect(logo.showWordmark, isFalse);
    expect(find.text('Koma'), findsNothing);
    expect(find.text('Local library'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing);

    service.dispose();
  });

  testWidgets(
      'download queue tile appears and navigates to DownloadQueueScreen',
      (tester) async {
    final service = await serviceWithChapters(0);
    await _pump(tester, service: service);

    expect(find.text('Download queue'), findsOneWidget);
    expect(find.text('No active downloads'), findsOneWidget);

    await tester.ensureVisible(find.text('Download queue'));
    await tester.pump();
    await tester.tap(find.text('Download queue'));
    await tester.pumpAndSettle();

    expect(find.text('No downloads in queue'), findsOneWidget);
    service.dispose();
  });
}
