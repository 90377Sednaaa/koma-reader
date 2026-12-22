import 'dart:io' as io;

import 'package:file/file.dart' as fs;
import 'package:file/local.dart' show LocalFileSystem;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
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

/// Two chapters of three pages each.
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
        for (var i = 1; i <= 2; i++)
          Chapter(
              id: 'c$i',
              number: i.toDouble(),
              title: 'Chapter $i',
              publishedAt: DateTime(2025, 2, 5 + i, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      [for (var i = 0; i < 3; i++) 'https://example.com/p${chapter.id}-$i.jpg'];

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

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

Future<void> _pump(WidgetTester tester,
    {ChapterSource? source, BaseCacheManager? pageCacheManager}) async {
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
      home: ReaderScreen(
          source: source ?? _PageSource(),
          entry: _entry,
          pageCacheManager: pageCacheManager),
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('long-press offers clipboard copy and save', (tester) async {
    await _pump(tester);

    await tester.longPress(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Page 1 of 3'), findsOneWidget);
    expect(find.text('Copy to clipboard'), findsOneWidget);
    expect(find.text('Save page'), findsOneWidget);
    // The url-copy variant is gone - the clipboard carries the IMAGE.
    expect(find.text('Copy page URL'), findsNothing);
    expect(find.text('Share page'), findsNothing);
  });

  testWidgets('long-press on a dead-end tile offers nothing', (tester) async {
    await _pump(tester);

    // One chapter source variant: swipe to the forward dead-end of a
    // single-chapter run is not possible with two chapters, so use the
    // START of book: drag right (> 60% past drag slop on 800px viewport) onto
    // the backward dead-end tile.
    await tester.drag(find.byType(MangaPagedViewer), const Offset(560, 0));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('START OF BOOK'), findsOneWidget);

    await tester.longPress(
        find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Page 1 of 3'), findsNothing);
    expect(find.text('Share page'), findsNothing);
  });

  _registerSaveTests();
}

class _ChannelCall {
  _ChannelCall(this.method, this.args);

  final String method;
  final Map<Object?, Object?> args;
  bool fileExisted = false;
}

/// Webp variant of the page source - SourceGamma's CDN serves webp, so
/// the saved file must keep that extension.
class _WebpPageSource extends _PageSource {
  @override
  Future<List<String>> pages(Chapter chapter) async =>
      [for (var i = 0; i < 3; i++) 'https://example.com/p${chapter.id}-$i.webp'];
}

/// Cache manager that serves real files whose names mimic the real cache
/// manager's entries: `<uuid>.file` - a name with no usable image
/// extension, exactly what flutter_cache_manager stores for online pages.
class _SavingCacheManager implements BaseCacheManager {
  _SavingCacheManager(this.files);

  static const _pkgFs = LocalFileSystem();

  /// Real cache files by url, plus their package:file wrappers for the
  /// BaseCacheManager signatures (whose File is package:file's interface).
  final Map<String, io.File> files;

  io.File _ioFile(String url) =>
      files[url] ?? (throw Exception('test: no cached file for $url'));

  fs.File _fileFor(String url) => _pkgFs.file(_ioFile(url).path);

  @override
  Stream<FileResponse> getFileStream(String url,
      {String? key,
      Map<String, String>? headers,
      bool withProgress = false}) async* {
    yield FileInfo(_fileFor(url), FileSource.Cache,
        DateTime.now().add(const Duration(hours: 1)), url);
  }

  @override
  Future<fs.File> getSingleFile(String url,
          {String? key, Map<String, String>? headers}) async =>
      _fileFor(url);

  @override
  Stream<FileInfo> getFile(String url,
          {String? key,
          Map<String, String>? headers,
          bool withProgress = false}) =>
      getFileStream(url, key: key, headers: headers).cast<FileInfo>();

  @override
  Future<FileInfo> downloadFile(String url,
          {String? key,
          Map<String, String>? authHeaders,
          bool force = false}) async =>
      FileInfo(_fileFor(url), FileSource.Cache,
          DateTime.now().add(const Duration(hours: 1)), url);

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      null;

  @override
  Future<FileInfo?> getFileFromMemory(String key) async => null;

  @override
  Future<fs.File> putFile(String url, Uint8List fileBytes,
          {String? key,
          String? eTag,
          Duration maxAge = const Duration(days: 30),
          String fileExtension = 'file'}) async =>
      _fileFor(url);

  @override
  Future<fs.File> putFileStream(String url, Stream<List<int>> source,
          {String? key,
          String? eTag,
          Duration maxAge = const Duration(days: 30),
          String fileExtension = 'file'}) async =>
      _fileFor(url);

  @override
  Future<void> removeFile(String key) async {}

  @override
  Future<void> emptyCache() async {}

  @override
  Future<void> dispose() async {}
}

/// Materializes real `<uuid>.file`-named cache files for [urls] under a
/// fresh host temp directory (sync IO is safe inside the FakeAsync zone).
/// [firstFileBytes] replaces the first file's contents - used to fake a
/// specific image format's magic bytes.
Map<String, io.File> _materializeCache(List<String> urls,
    {List<int>? firstFileBytes}) {
  final dir = io.Directory.systemTemp.createTempSync('koma_save_cache');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final files = <String, io.File>{};
  for (var i = 0; i < urls.length; i++) {
    final file =
        io.File('${dir.path}/7c9e${i}f7-8b4d-11ef-9d2a-0242ac1${i}0002.file');
    file.writeAsBytesSync(i == 0 && firstFileBytes != null
        ? firstFileBytes
        : List.generate(24, (b) => (b + i) & 0xff));
    files[urls[i]] = file;
  }
  return files;
}

/// Mocks the gal + path_provider channels. Only gal calls are recorded.
List<_ChannelCall> _mockSaveChannels(WidgetTester tester,
    {required bool granted}) {
  final calls = <_ChannelCall>[];
  const galChannel = MethodChannel('gal');
  const providerChannel = MethodChannel('plugins.flutter.io/path_provider');

  tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(galChannel, (call) async {
    final record = _ChannelCall(call.method, call.arguments as Map? ?? {});
    calls.add(record);
    switch (call.method) {
      case 'requestPermission':
      case 'hasPermission':
      case 'requestAccess':
      case 'hasAccess':
        return granted;
      case 'putImage':
        record.fileExisted =
            io.File(call.arguments['path'] as String).existsSync();
        return null;
      default:
        return null;
    }
  });
  // Answers the directories DefaultCacheManager (page prefetch, unmanaged)
  // asks for, so those calls stay tolerated inside the FakeAsync zone.
  final scratch = io.Directory.systemTemp.createTempSync('koma_save_prov');
  addTearDown(() {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
  });
  tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(providerChannel, (call) async {
    switch (call.method) {
      case 'getTemporaryDirectory':
      case 'getApplicationDocumentsDirectory':
      case 'getApplicationSupportDirectory':
        return scratch.path;
      default:
        return null;
    }
  });
  addTearDown(() {
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(galChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, null);
  });
  return calls;
}

/// Drives the long-press sheet's Save action through the real-IO rounds
/// (temp copy, gal channel, cleanup) inside the FakeAsync zone: alternate
/// pumps with real-async windows until everything settles.
Future<void> _runSave(WidgetTester tester) async {
  await tester.longPress(find.byKey(const ValueKey('reader_gesture_catcher')));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text('Save page'));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
  }
  await tester.pump(const Duration(milliseconds: 400));
}

/// Save-page gallery flow: the requestAccess gate and the real-extension
/// temp copy that never hands gal a bare `<uuid>.file` cache name.
void _registerSaveTests() {
  testWidgets(
      'save requests gallery access and hands gal a real-extension copy',
      (tester) async {
    final files = _materializeCache([
      'https://example.com/pc1-0.jpg',
      'https://example.com/pc1-1.jpg',
      'https://example.com/pc1-2.jpg',
    ]);
    final calls = _mockSaveChannels(tester, granted: true);
    await _pump(tester, pageCacheManager: _SavingCacheManager(files));

    await _runSave(tester);

    expect(find.text('Saved to your gallery'), findsOneWidget);
    final methods = [for (final c in calls) c.method];
    expect(methods.first, 'requestPermission');
    expect(methods.last, 'putImage');
    final put = calls.lastWhere((c) => c.method == 'putImage');
    final path = put.args['path'] as String;
    // The cache entry's bare `<uuid>.file` name never reaches gal:
    // MediaStore rejects unknown extensions on Android 11+.
    expect(path, endsWith('.jpg'));
    expect(path.contains('.file'), isFalse);
    expect(put.args['album'], 'Koma');
    expect(put.fileExisted, isTrue);
  });

  testWidgets('webp pages save with their webp extension', (tester) async {
    final files = _materializeCache([
      'https://example.com/pc1-0.webp',
      'https://example.com/pc1-1.webp',
      'https://example.com/pc1-2.webp',
    ]);
    final calls = _mockSaveChannels(tester, granted: true);
    await _pump(
      tester,
      source: _WebpPageSource(),
      pageCacheManager: _SavingCacheManager(files),
    );

    await _runSave(tester);

    expect(find.text('Saved to your gallery'), findsOneWidget);
    final put = calls.lastWhere((c) => c.method == 'putImage');
    expect(put.args['path'] as String, endsWith('.webp'));
  });

  testWidgets('saved extension follows the bytes, not the url (.jpg png)',
      (tester) async {
    final files = _materializeCache(
      [
        'https://example.com/pc1-0.jpg',
        'https://example.com/pc1-1.jpg',
        'https://example.com/pc1-2.jpg',
      ],
      // PNG magic under a .jpg url - what scraped CDNs actually serve.
      firstFileBytes: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    );
    final calls = _mockSaveChannels(tester, granted: true);
    await _pump(tester, pageCacheManager: _SavingCacheManager(files));

    await _runSave(tester);

    expect(find.text('Saved to your gallery'), findsOneWidget);
    final put = calls.lastWhere((c) => c.method == 'putImage');
    expect(put.args['path'] as String, endsWith('.png'));
  });

  testWidgets('denied gallery access never hands a file to gal',
      (tester) async {
    final files = _materializeCache([
      'https://example.com/pc1-0.jpg',
      'https://example.com/pc1-1.jpg',
      'https://example.com/pc1-2.jpg',
    ]);
    final calls = _mockSaveChannels(tester, granted: false);
    await _pump(tester, pageCacheManager: _SavingCacheManager(files));

    await _runSave(tester);

    expect(find.text('Gallery access is off - allow it in Settings.'),
        findsOneWidget);
    expect([for (final c in calls) c.method].where((m) => m == 'putImage'),
        isEmpty);
  });
}
