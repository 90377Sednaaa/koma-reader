import 'dart:io';

import 'package:file/file.dart' as fs;
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/screens/reader/reader_prefetch_queue.dart';
import 'package:koma/main.dart' show recommendedImageCacheBytes;
import 'package:koma/screens/reader/reader_border_crop.dart';
import 'package:koma/screens/reader/tall_strip_splitter.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_native_image_provider.dart';
import 'package:koma/services/mihon/mihon_page_list_cache.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_mihon_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MihonExtensionService.debugMockAndroid = false;
    TallStripCache.clear();
  });

  tearDown(() {
    MihonExtensionService.debugMockAndroid = false;
    TallStripCache.clear();
  });

  group('Part B1: ReaderPrefetchQueue Chunk-1 priority', () {
    test('pauses background prefetches while active page is loading and drains on settle', () async {
      final started = <String>[];
      final queue = ReaderPrefetchQueue(
        loader: (url) async {
          started.add(url);
        },
        maxConcurrency: 2,
      );

      queue.setActivePageLoading(true, pageIndex: 2);
      expect(queue.isActivePageLoading, isTrue);

      queue.schedule(
        anchorIndex: 2,
        requests: const [
          PrefetchRequest(pageIndex: 4, url: 'https://img/p4.jpg'),
          PrefetchRequest(pageIndex: 1, url: 'https://img/p1.jpg'),
          PrefetchRequest(pageIndex: 3, url: 'https://img/p3.jpg'),
        ],
      );

      // While active page 2 loads, only anchor + 1 (p3) is allowed to start.
      expect(started, ['https://img/p3.jpg']);
      expect(queue.pendingCount, 2);

      // Releasing an unrelated page index must not drop the gate.
      queue.setActivePageLoading(false, pageIndex: 99);
      expect(started, ['https://img/p3.jpg']);

      // Releasing the active page drains forward (+1) before backward (-1) and +2.
      queue.setActivePageLoading(false, pageIndex: 2);
      await Future<void>.delayed(Duration.zero);

      expect(started, [
        'https://img/p3.jpg',
        'https://img/p1.jpg',
        'https://img/p4.jpg',
      ]);
      queue.dispose();
    });
  });

  group('Part B1: MihonSourceAdapter lazy page resolution & deferred caching', () {
    test('returns deferred page refs without caching unresolved HTML URLs until all resolve', () async {
      MihonExtensionService.debugMockAndroid = true;
      final fake = FakeMihonChannel(channelName: 'koma/mihon_lazy_test');
      addTearDown(fake.dispose);
      fake.responses['getPages'] = [
        {'index': 0, 'url': '/p/0', 'imageUrl': null},
        {'index': 1, 'url': '/p/1', 'imageUrl': 'https://cdn.example.com/1.jpg'},
      ];
      fake.responses['resolvePageUrl'] = 'https://cdn.example.com/0.jpg';

      final service = MihonExtensionService(
        channel: MethodChannel(fake.channelName),
      );
      final pageCache = MihonPageListCache();
      await pageCache.clear();
      final adapter = MihonSourceAdapter(
        sourceId: '101',
        sourceName: 'LazyExt',
        baseUrl: 'https://example.com',
        service: service,
        pageCache: pageCache,
      );
      final chapter = Chapter(
        id: '/ch/1',
        number: 1,
        title: 'Ch 1',
        publishedAt: DateTime(2026, 1, 1),
      );

      final refs = await adapter.pagesLazy(chapter);
      expect(refs, hasLength(2));
      expect(refs[0].isResolved, isFalse);
      expect(refs[0].pageUrl, '/p/0');
      expect(refs[1].isResolved, isTrue);
      expect(refs[1].imageUrl, 'https://cdn.example.com/1.jpg');
      fake.expectArgs('getPages', {'lazy': true});
      // Must NOT persist partial/unresolved page list into MihonPageListCache.
      expect(pageCache.read('101', '/ch/1'), isNull);

      final resolved0 = await adapter.resolvePageUrl(refs[0]);
      expect(resolved0, 'https://cdn.example.com/0.jpg');
      fake.expectArgs('resolvePageUrl', {'index': 0, 'url': '/p/0'});
      refs[0] = refs[0].copyWith(imageUrl: resolved0);

      await adapter.cacheResolvedPagesIfComplete(chapter, refs);
      expect(
        pageCache.read('101', '/ch/1'),
        ['https://cdn.example.com/0.jpg', 'https://cdn.example.com/1.jpg'],
      );
    });
  });

  group('Part B2: MihonExtensionService native proxy & MihonNativeImageProvider', () {
    test('forwards fetchImageToFile and cancelImageFetches arguments cleanly', () async {
      MihonExtensionService.debugMockAndroid = true;
      final fake = FakeMihonChannel(channelName: 'koma/mihon_proxy_test');
      addTearDown(fake.dispose);
      fake.responses['fetchImageToFile'] = '/tmp/cached.jpg';
      fake.responses['cancelImageFetches'] = true;

      final service = MihonExtensionService(
        channel: MethodChannel(fake.channelName),
      );

      final path = await service.fetchImageToFile(
        sourceId: '55',
        url: 'https://cdn.example.com/p.jpg',
        pool: 'cover',
        forceRefresh: true,
        tag: 'mihon_55:ch1',
      );
      expect(path, '/tmp/cached.jpg');
      fake.expectArgs('fetchImageToFile', {
        'sourceId': '55',
        'url': 'https://cdn.example.com/p.jpg',
        'pool': 'cover',
        'forceRefresh': true,
        'tag': 'mihon_55:ch1',
      });

      await service.cancelImageFetches(tag: 'mihon_55:ch1');
      fake.expectArgs('cancelImageFetches', {'tag': 'mihon_55:ch1'});
    });

    test('MihonNativeImageProvider equality ignores fetchTag and distinguishes generation', () {
      const a = MihonNativeImageProvider(
        sourceId: '55',
        url: 'https://cdn.example.com/p.jpg',
        fetchTag: 'tagA',
        maxWidth: 1080,
      );
      const b = MihonNativeImageProvider(
        sourceId: '55',
        url: 'https://cdn.example.com/p.jpg',
        fetchTag: 'tagB',
        maxWidth: 1080,
      );
      const retried = MihonNativeImageProvider(
        sourceId: '55',
        url: 'https://cdn.example.com/p.jpg',
        generation: 1,
        maxWidth: 1080,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(retried)));
    });

    test('DownloadAwareCacheManager.localFileForUrl finds downloaded page without network', () async {
      final root = await Directory.systemTemp.createTemp('koma_offline_lookup');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final store = DownloadStore();
      await store.load();
      await store.recordTitle('m1', sourceId: 'mihon_1', title: 'Test', coverUrl: '');
      await store.recordChapter(
        'm1',
        'ch1',
        label: 'Ch 1',
        number: 1,
        pages: ['https://cdn.example.com/off0.jpg'],
        bytes: 4,
      );
      final relPath = store.pathForUrl('https://cdn.example.com/off0.jpg');
      expect(relPath, isNotNull);
      final diskFile = File('${root.path}/$relPath')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3, 4]);

      final manager = DownloadAwareCacheManager(
        store: store,
        root: root,
        fallback: _NoopCacheManager(),
      );
      final found = manager.localFileForUrl('https://cdn.example.com/off0.jpg');
      expect(found?.path, diskFile.path);
    });
  });

  group('Part B3: Native BitmapRegionDecoder tall-strip tiling', () {
    test('sliceTallImageNative invokes koma/image_region and returns tile paths', () async {
      MihonExtensionService.debugMockAndroid = true;
      const testChannel = MethodChannel('koma/image_region_test');
      Map<dynamic, dynamic>? receivedArgs;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        expect(call.method, 'sliceTallImage');
        receivedArgs = call.arguments as Map<dynamic, dynamic>;
        return ['/cache/t0.jpg', '/cache/t1.jpg'];
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final tiles = await sliceTallImageNative(
        '/cache/tall.jpg',
        maxHeight: 4096,
        tileHeight: 2048,
        channel: testChannel,
      );
      expect(tiles, ['/cache/t0.jpg', '/cache/t1.jpg']);
      expect(receivedArgs, {
        'path': '/cache/tall.jpg',
        'maxHeight': 4096,
        'tileHeight': 2048,
      });
    });

    test('sliceTallImageNative returns null on non-Android hosts', () async {
      MihonExtensionService.debugMockAndroid = false;
      final tiles = await sliceTallImageNative('/cache/tall.jpg');
      expect(tiles, isNull);
    });
  });

  group('Part B4: RAM-scaled ImageCache budget', () {
    test('recommendedImageCacheBytes scales across 4GB, 6GB, and 8GB+ tiers', () {
      const gb = 1024 * 1024 * 1024;
      expect(recommendedImageCacheBytes(0), 192 << 20);
      expect(recommendedImageCacheBytes(3 * gb), 128 << 20);
      expect(recommendedImageCacheBytes(4 * gb), 128 << 20);
      expect(recommendedImageCacheBytes(6 * gb), 192 << 20);
      expect(recommendedImageCacheBytes(8 * gb), 256 << 20);
      expect(recommendedImageCacheBytes(12 * gb), 256 << 20);
    });
  });

  group('Part B5: Native border-crop detection', () {
    test('detectBordersNative invokes koma/image_region and clamps insets', () async {
      MihonExtensionService.debugMockAndroid = true;
      const testChannel = MethodChannel('koma/image_region_border_test');
      Map<dynamic, dynamic>? receivedArgs;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        expect(call.method, 'detectBorders');
        receivedArgs = call.arguments as Map<dynamic, dynamic>;
        return [0.05, 0.10, 0.08, 0.25];
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final insets = await detectBordersNative(
        '/cache/page.jpg',
        channel: testChannel,
      );
      expect(receivedArgs, {
        'path': '/cache/page.jpg',
        'maxTrimFraction': kMaxBorderTrimFraction,
      });
      expect(
        insets,
        const BorderCropInsets(
          left: 0.05,
          top: 0.10,
          right: 0.08,
          bottom: kMaxBorderTrimFraction,
        ),
      );
    });

    test('detectBordersNative returns null on non-Android hosts', () async {
      MihonExtensionService.debugMockAndroid = false;
      final insets = await detectBordersNative('/cache/page.jpg');
      expect(insets, isNull);
    });
  });
}

class _NoopCacheManager implements BaseCacheManager {
  @override
  Future<void> dispose() async {}
  @override
  Future<FileInfo> downloadFile(String url,
          {String? key, Map<String, String>? authHeaders, bool force = false}) =>
      Future.error(UnimplementedError());
  @override
  Future<void> emptyCache() async {}
  @override
  Stream<FileInfo> getFile(String url,
          {String? key, Map<String, String>? headers}) =>
      const Stream.empty();
  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      null;
  @override
  Future<FileInfo?> getFileFromMemory(String key) async => null;
  @override
  Stream<FileResponse> getFileStream(String url,
          {String? key, Map<String, String>? headers, bool withProgress = false}) =>
      const Stream.empty();
  @override
  Future<fs.File> getSingleFile(String url,
          {String? key, Map<String, String>? headers}) =>
      Future.error(UnimplementedError());
  @override
  Future<fs.File> putFile(String url, Uint8List fileBytes,
          {String? key,
          String? eTag,
          Duration maxAge = const Duration(days: 30),
          String fileExtension = 'file'}) =>
      Future.error(UnimplementedError());
  @override
  Future<fs.File> putFileStream(String url, Stream<List<int>> source,
          {String? key,
          String? eTag,
          Duration maxAge = const Duration(days: 30),
          String fileExtension = 'file'}) =>
      Future.error(UnimplementedError());
  @override
  Future<void> removeFile(String key) async {}
}
