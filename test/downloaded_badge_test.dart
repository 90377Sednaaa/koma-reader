import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/widgets/downloaded_badge.dart';

class _FakeSource extends ChapterSource {
  @override
  String get id => 'source_beta';
  @override
  String get name => 'SourceBeta';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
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

void main() {
  late Directory root;
  late DownloadStore store;
  late DownloadService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('dl_badge_test');
    store = DownloadStore();
    await store.load();
    service = DownloadService(store: store, root: root, sources: [_FakeSource()]);
  });

  tearDown(() async {
    service.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets('DownloadedBadge renders count pill when chapters exist',
      (tester) async {
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Ch. 1', number: 1, pages: ['https://example.com/1.jpg'], bytes: 100);
    await store.recordChapter('mdS1', 'c2',
        label: 'Ch. 2', number: 2, pages: ['https://example.com/2.jpg'], bytes: 100);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: DownloadedBadge(bookmarkKey: 'mdS1'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
    expect(find.text('2 ch'), findsOneWidget);
  });

  testWidgets('DownloadedBadge renders only glyph when 1 chapter exists',
      (tester) async {
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Ch. 1', number: 1, pages: ['https://example.com/1.jpg'], bytes: 100);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: DownloadedBadge(bookmarkKey: 'mdS1'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
    expect(find.text('1 ch'), findsNothing);
  });

  testWidgets('DownloadedBadge renders nothing when 0 chapters or selection mode',
      (tester) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: DownloadedBadge(bookmarkKey: 'mdS1'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.download_done_rounded), findsNothing);

    // Now test with selectionMode = true even when chapters exist
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Ch. 1', number: 1, pages: ['https://example.com/1.jpg'], bytes: 100);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: DownloadedBadge(bookmarkKey: 'mdS1', selectionMode: true),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.download_done_rounded), findsNothing);
  });
}
