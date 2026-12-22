import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/profile/download_queue_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _StubSource extends ChapterSource {
  @override
  String get id => 'stub';
  @override
  String get name => 'Stub';
  @override
  String get keyPrefix => 'st';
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
}

void main() {
  late Directory root;
  late DownloadStore store;
  late DownloadService downloads;
  late BookmarkProvider bookmarks;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('koma_dl_storage_');
    store = DownloadStore();
    await store.load();
    downloads = DownloadService(
      store: store,
      root: root,
      sources: [_StubSource()],
      fetcher: (_, _) async => Uint8List(64),
    );
    bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
  });

  tearDown(() async {
    downloads.dispose();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('deleteChapter prunes parent title record when last chapter is deleted',
      () async {
    await store.recordTitle(
      'st1',
      title: 'One Shot',
      coverUrl: '',
      sourceId: 'stub',
      sourceKey: '1',
    );
    await store.recordChapter(
      'st1',
      'c1',
      label: 'Ch. 1',
      number: 1,
      pages: ['1.png'],
      bytes: 1024,
    );
    expect(store.titleOf('st1'), isNotNull);
    expect(store.bytesForChapter('st1', 'c1'), 1024);

    await downloads.deleteChapter('st1', 'c1');
    expect(store.chapterCount('st1'), 0);
    expect(store.titleOf('st1'), isNull);
  });

  test('summarizeReadChapters and deleteReadChapters reclaim only completed chapters',
      () async {
    await store.recordTitle(
      'stS1',
      title: 'Frieren',
      coverUrl: '',
      sourceId: 'stub',
      sourceKey: 'S1',
    );
    await store.recordChapter(
      'stS1',
      'c1',
      label: 'Ch. 1',
      number: 1,
      pages: ['1.png'],
      bytes: 2 * 1024 * 1024,
    );
    await store.recordChapter(
      'stS1',
      'c2',
      label: 'Ch. 2',
      number: 2,
      pages: ['1.png'],
      bytes: 3 * 1024 * 1024,
    );

    // Mark c1 as completed (unsaved local progress).
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'Frieren', coverUrl: ''),
      keyOverride: 'stS1',
      sourceId: 'stub',
      sourceKey: 'S1',
      chapterId: 'c1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 10,
      totalPages: 11,
      totalChapters: 2,
      chapterCompleted: true,
    );

    final summary = downloads.summarizeReadChapters(bookmarks);
    expect(summary.chapterCount, 1);
    expect(summary.totalBytes, 2 * 1024 * 1024);
    expect(summary.chapterIdsByTitle['stS1'], ['c1']);

    final freed = await downloads.deleteReadChapters(bookmarks);
    expect(freed.chapterCount, 1);
    expect(store.isDownloaded('stS1', 'c1'), isFalse);
    expect(store.isDownloaded('stS1', 'c2'), isTrue);
    expect(store.bytesFor('stS1'), 3 * 1024 * 1024);
  });

  testWidgets('DownloadQueueScreen Storage tab shows series storage and deletes read chapters',
      (tester) async {
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (_) async => root.path);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathChannel, null);
    });
    await tester.runAsync(() async {
      await store.recordTitle(
        'stS1',
        title: 'Frieren',
        coverUrl: '',
        sourceId: 'stub',
        sourceKey: 'S1',
      );
      await store.recordChapter(
        'stS1',
        'c1',
        label: 'Ch. 1',
        number: 1,
        pages: ['1.png'],
        bytes: 2 * 1024 * 1024,
      );
      await store.recordChapter(
        'stS1',
        'c2',
        label: 'Ch. 2',
        number: 2,
        pages: ['1.png'],
        bytes: 4 * 1024 * 1024,
      );

      await bookmarks.saveProgress(
        manga: const Manga(id: 0, title: 'Frieren', coverUrl: ''),
        keyOverride: 'stS1',
        sourceId: 'stub',
        sourceKey: 'S1',
        chapterId: 'c1',
        chapterLabel: 'Ch. 1',
        chapterIndex: 0,
        page: 10,
        totalPages: 11,
        totalChapters: 2,
        chapterCompleted: true,
      );
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const DownloadQueueScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('6.0 MB'), findsOneWidget);
    expect(find.text('Frieren'), findsOneWidget);
    expect(find.byKey(const ValueKey('delete_read_chapters_button')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('delete_read_chapters_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Delete read chapters?'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(store.isDownloaded('stS1', 'c1'), isFalse);
    expect(store.isDownloaded('stS1', 'c2'), isTrue);
    expect(find.text('4.0 MB'), findsOneWidget);
  });
}
