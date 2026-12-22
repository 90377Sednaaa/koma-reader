import 'dart:async';
import 'dart:typed_data';

import 'package:file/file.dart' as fs;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/widgets/koma_expressive_progress.dart';
import 'package:koma/widgets/koma_morphing_loader.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _PageSource extends ChapterSource {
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
          publishedAt: DateTime(2025, 2, 5),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [
        'https://example.com/p0.jpg',
        'https://example.com/p1.jpg',
        'https://example.com/p2.jpg',
      ];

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

/// Reports one progress chunk and then holds the download open, so the
/// vertical placeholder stays on screen with a known percentage.
class _ProgressCacheManager implements BaseCacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    yield DownloadProgress(url, 100, 42);
    await Completer<void>().future;
  }

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      null;

  @override
  Future<FileInfo?> getFileFromMemory(String key) async => null;

  @override
  Stream<FileInfo> getFile(String url,
          {String? key, Map<String, String>? headers}) =>
      const Stream<FileInfo>.empty();

  @override
  Future<fs.File> getSingleFile(String url,
          {String? key, Map<String, String>? headers}) =>
      Future<fs.File>.error(StateError('not reached'));

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) =>
      Future<FileInfo>.error(StateError('not reached'));

  @override
  Future<fs.File> putFile(
    String url,
    Uint8List fileBytes, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) =>
      Future<fs.File>.error(StateError('not reached'));

  @override
  Future<fs.File> putFileStream(
    String url,
    Stream<List<int>> source, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) =>
      Future<fs.File>.error(StateError('not reached'));

  @override
  Future<void> removeFile(String key) async {}
  @override
  Future<void> emptyCache() async {}
  @override
  Future<void> dispose() async {}
}

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

void main() {
  group('readerLoadProgress', () {
    test('returns the byte fraction when the total is known', () {
      expect(readerLoadProgress(25, 100), 0.25);
      expect(readerLoadProgress(100, 100), 1.0);
    });

    test('returns null for an unknown, zero or invalid total', () {
      expect(readerLoadProgress(10, null), isNull);
      expect(readerLoadProgress(10, 0), isNull);
      expect(readerLoadProgress(10, -5), isNull);
    });

    test('clamps an over-reported download into range', () {
      expect(readerLoadProgress(150, 100), 1.0);
    });
  });

  group('ReaderPageLoading', () {
    testWidgets('unknown progress shows expressive spinner with no Loading page text',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ReaderPageLoading()),
      ));

      expect(find.textContaining('Loading page'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(KomaMorphingLoader), findsNothing);
      final spinner = tester.widget<KomaCircularProgressIndicator>(
          find.byType(KomaCircularProgressIndicator));
      expect(spinner.value, isNull);
    });

    testWidgets('known progress forwards value to expressive spinner without a top bar',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ReaderPageLoading(progress: 0.42)),
      ));

      expect(find.textContaining('Loading page'), findsNothing);
      expect(find.byType(KomaMorphingLoader), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final spinner = tester.widget<KomaCircularProgressIndicator>(
          find.byType(KomaCircularProgressIndicator));
      expect(spinner.value, 0.42);
    });
  });

  testWidgets('vertical page placeholder reports download percentage',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReaderPageImage(
          urls: const ['https://example.com/page.jpg'],
          cacheManager: _ProgressCacheManager(),
          retryButtonKey: const Key('retry'),
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('42%'), findsOneWidget);
    final ring = tester.widget<KomaCircularProgressIndicator>(
        find.byType(KomaCircularProgressIndicator));
    expect(ring.value, 0.42);
  });

  testWidgets('paged gallery feeds image chunk events into the loader',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
      value: bookmarks,
      child: MaterialApp(
        home: ReaderScreen(source: _PageSource(), entry: _entry),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    final gallery =
        tester.widget<MangaPagedViewer>(find.byType(MangaPagedViewer));
    expect(gallery.loadingBuilder, isNotNull);

    final context = tester.element(find.byType(MangaPagedViewer));
    final built = gallery.loadingBuilder!(
      context,
      const ImageChunkEvent(
        cumulativeBytesLoaded: 25,
        expectedTotalBytes: 100,
      ),
    );

    expect(built, isA<ReaderPageLoading>());
    expect((built as ReaderPageLoading).progress, 0.25);
  });

  testWidgets('ReaderScreen chapter loading canvas renders expressive spinner without mascot or morphing loader',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final pendingSource = _PendingChaptersSource();
    await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
      value: bookmarks,
      child: MaterialApp(
        home: ReaderScreen(source: pendingSource, entry: _entry),
      ),
    ));
    await tester.pump();

    expect(find.byKey(const ValueKey('reader_chapter_loading_canvas')),
        findsOneWidget);
    expect(find.byType(KomaCircularProgressIndicator), findsOneWidget);
    expect(find.byType(KomaMorphingLoader), findsNothing);
    expect(find.byType(Image), findsNothing);
  });
}

class _PendingChaptersSource extends _PageSource {
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) =>
      Completer<List<Chapter>>().future;
}
