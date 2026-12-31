import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_image_decode.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_prewarm_service.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_native_image_provider.dart';
import 'package:koma/services/mihon/mihon_page_list_cache.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_mihon_channel.dart';

final Uint8List _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
  'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _NoopBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _OrderedEventSource extends ChapterSource {
  final List<String> events = [];
  final List<Chapter> seedChapters = [
    Chapter(
      id: 'c1',
      number: 1,
      title: 'Chapter 1',
      publishedAt: DateTime(2026, 1, 1),
    ),
    Chapter(
      id: 'c2',
      number: 2,
      title: 'Chapter 2',
      publishedAt: DateTime(2026, 1, 2),
    ),
  ];

  @override
  String get id => 'test_online_order';
  @override
  String get name => 'Ordered Source';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    events.add('chapters');
    return seedChapters;
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    events.add('pages:${chapter.id}');
    return [
      for (var i = 0; i < 6; i++)
        'https://example.com/${chapter.id}/p$i.jpg',
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MihonExtensionService.debugMockAndroid = false;
    MihonNativeImageProvider.clearResolvedPaths();
    ChapterPrewarmService.instance.clear();
  });

  tearDown(() {
    MihonExtensionService.debugMockAndroid = false;
    MihonNativeImageProvider.clearResolvedPaths();
    ChapterPrewarmService.instance.clear();
  });

  group('MihonNativeImageProvider zero-IPC resolved-path fast path', () {
    test('decodes directly from remembered disk path with zero MethodChannel calls', () async {
      final dir = await Directory.systemTemp.createTemp('koma_fast_path_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final imgFile = File('${dir.path}/p1.png')..writeAsBytesSync(_png1x1);

      MihonExtensionService.debugMockAndroid = true;
      final fake = FakeMihonChannel(channelName: 'koma/mihon_fast_path_test');
      addTearDown(fake.dispose);
      fake.responses['fetchImageToFile'] = imgFile.path;
      final service = MihonExtensionService(
        channel: MethodChannel(fake.channelName),
      );

      const url = 'https://cdn.example.com/warm_p1.png';
      MihonNativeImageProvider.rememberResolvedPathForUrl(
        '42',
        url,
        imgFile.path,
        pool: 'reader',
      );

      final provider = MihonNativeImageProvider(
        sourceId: '42',
        url: url,
        pool: 'reader',
        service: service,
      );
      final completer = Completer<ImageInfo>();
      final stream = provider.resolve(ImageConfiguration.empty);
      late ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!completer.isCompleted) completer.complete(info);
          stream.removeListener(listener);
        },
        onError: (e, st) {
          if (!completer.isCompleted) completer.completeError(e, st);
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);
      final info = await completer.future;
      info.dispose();

      expect(
        fake.calls,
        isEmpty,
        reason: 'Warm disk path must decode directly without MethodChannel IPC',
      );
    });

    test('falls back to fetchImageToFile when remembered file was evicted and on retry generation > 0', () async {
      final dir = await Directory.systemTemp.createTemp('koma_fallback_path_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final realFile = File('${dir.path}/recovered.png')
        ..writeAsBytesSync(_png1x1);

      MihonExtensionService.debugMockAndroid = true;
      final fake = FakeMihonChannel(channelName: 'koma/mihon_fallback_test');
      addTearDown(fake.dispose);
      fake.responses['fetchImageToFile'] = realFile.path;
      final service = MihonExtensionService(
        channel: MethodChannel(fake.channelName),
      );

      const url = 'https://cdn.example.com/evicted_p2.png';
      MihonNativeImageProvider.rememberResolvedPathForUrl(
        '42',
        url,
        '${dir.path}/missing_evicted.png',
        pool: 'reader',
      );

      Future<void> resolveProvider(MihonNativeImageProvider provider) async {
        final completer = Completer<ImageInfo>();
        final stream = provider.resolve(ImageConfiguration.empty);
        late ImageStreamListener listener;
        listener = ImageStreamListener(
          (info, _) {
            if (!completer.isCompleted) completer.complete(info);
            stream.removeListener(listener);
          },
          onError: (e, st) {
            if (!completer.isCompleted) completer.completeError(e, st);
            stream.removeListener(listener);
          },
        );
        stream.addListener(listener);
        final info = await completer.future;
        info.dispose();
      }

      // Evicted remembered path falls back to native IPC seamlessly.
      await resolveProvider(MihonNativeImageProvider(
        sourceId: '42',
        url: url,
        pool: 'reader',
        service: service,
      ));
      expect(fake.calls.where((c) => c.method == 'fetchImageToFile'), hasLength(1));
      expect(
        MihonNativeImageProvider.resolvedFilePathForUrl('42', url, pool: 'reader'),
        realFile.path,
      );

      // Manual retry (generation > 0) always bypasses remembered path with forceRefresh.
      await resolveProvider(MihonNativeImageProvider(
        sourceId: '42',
        url: url,
        pool: 'reader',
        generation: 1,
        service: service,
      ));
      final fetchCalls =
          fake.calls.where((c) => c.method == 'fetchImageToFile').toList();
      expect(fetchCalls, hasLength(2));
      expect((fetchCalls.last.arguments as Map)['forceRefresh'], isTrue);
    });
  });

  group('ReaderScreen online chapter-open prioritization', () {
    testWidgets(
      'fetches active chapter pages BEFORE running background chapter-list refresh when initialChapters are provided',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final source = _OrderedEventSource();
        final entry = const SourceEntry(
          sourceId: 'test_online_order',
          key: 'series-1',
          title: 'Test Series',
          coverUrl: '',
        );
        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _NoopBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        await bookmarks.ensureLocalProgressLoaded();

        await tester.pumpWidget(
          ChangeNotifierProvider<BookmarkProvider>.value(
            value: bookmarks,
            child: MaterialApp(
              home: ReaderScreen(
                source: source,
                entry: entry,
                initialChapters: source.seedChapters,
                initialChapterIndex: 0,
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 300));

        expect(source.events, contains('pages:c1'));
        expect(source.events, contains('chapters'));
        expect(
          source.events.indexOf('pages:c1'),
          lessThan(source.events.indexOf('chapters')),
          reason:
              'Opening chapter pages must run before background chapter-list refresh',
        );
      },
    );

    testWidgets(
      'disk-only lookahead page (+3) promotes into ImageCache when advancing to page 1 with zero duplicate IPC',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final dir = Directory.systemTemp.createTempSync('koma_promote_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });
        final imgFile = File('${dir.path}/page.png')..writeAsBytesSync(_png1x1);

        MihonExtensionService.debugMockAndroid = true;
        final fake = FakeMihonChannel();
        addTearDown(fake.dispose);
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();

        final c1Pages = [
          for (var i = 0; i < 6; i++)
            {'index': i, 'url': '', 'imageUrl': 'https://cdn.example.com/c1/p$i.png'},
        ];
        final c0Pages = [
          for (var i = 0; i < 4; i++)
            {'index': i, 'url': '', 'imageUrl': 'https://cdn.example.com/c0/p$i.png'},
        ];
        fake.responses['getChapters'] = [
          {'url': '/ch/0', 'name': 'Chapter 0', 'chapter_number': 0.0},
          {'url': '/ch/1', 'name': 'Chapter 1', 'chapter_number': 1.0},
        ];
        fake.responses['getPages'] = c1Pages;
        fake.responses['fetchImageToFile'] = imgFile.path;

        // Route chapter-specific page lists cleanly.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('koma/mihon_extension'),
          (call) async {
            fake.calls.add(call);
            if (call.method == 'getPages') {
              final args = call.arguments as Map;
              if (args['chapterUrl'] == '/ch/0') return c0Pages;
              return c1Pages;
            }
            if (call.method == 'fetchImageToFile') return imgFile.path;
            if (call.method == 'getChapters') return fake.responses['getChapters'];
            return null;
          },
        );

        final source = MihonSourceAdapter(
          sourceId: '42',
          sourceName: 'Test Mihon',
          baseUrl: 'https://cdn.example.com',
          pageCache: MihonPageListCache(),
        );
        final chapters = [
          Chapter(
            id: '/ch/0',
            number: 0,
            title: 'Chapter 0',
            publishedAt: DateTime(2026, 1, 1),
          ),
          Chapter(
            id: '/ch/1',
            number: 1,
            title: 'Chapter 1',
            publishedAt: DateTime(2026, 1, 2),
          ),
        ];
        final entry = const SourceEntry(
          sourceId: 'mihon_42',
          key: '/manga/promote',
          title: 'Promote Test',
          coverUrl: '',
        );
        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _NoopBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        await bookmarks.ensureLocalProgressLoaded();

        await tester.pumpWidget(
          ChangeNotifierProvider<BookmarkProvider>.value(
            value: bookmarks,
            child: MaterialApp(
              home: ReaderScreen(
                source: source,
                entry: entry,
                initialChapters: chapters,
                initialChapterIndex: 1,
              ),
            ),
          ),
        );

        // Pump initial prefs + page list load, then let real ImmutableBuffer
        // decodes complete so Page 0 settles and _prefetchQueue drains +2/+3.
        for (var round = 0; round < 4; round++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 40));
          });
        }
        await tester.pump(const Duration(milliseconds: 100));

        const p2Url = 'https://cdn.example.com/c1/p2.png';
        const p3Url = 'https://cdn.example.com/c1/p3.png';
        const prevTailUrl = 'https://cdn.example.com/c0/p3.png';
        final p3FetchesBefore = fake.calls
            .where((c) =>
                c.method == 'fetchImageToFile' &&
                (c.arguments as Map)['url'] == p3Url)
            .length;
        expect(
          p3FetchesBefore,
          1,
          reason: 'Page +3 should warm to disk once while on page 0',
        );
        expect(
          MihonNativeImageProvider.resolvedFilePathForUrl('42', p3Url),
          imgFile.path,
        );

        final decodeWidth = readerDecodeWidthForMetrics(
          logicalWidth: 400,
          devicePixelRatio: 1.0,
        );
        final p2Provider = MihonNativeImageProvider(
          sourceId: '42',
          url: p2Url,
          pool: 'reader',
          maxWidth: decodeWidth,
          cacheManager: DownloadAwareCacheManager.instance,
        );
        final p3Provider = MihonNativeImageProvider(
          sourceId: '42',
          url: p3Url,
          pool: 'reader',
          maxWidth: decodeWidth,
          cacheManager: DownloadAwareCacheManager.instance,
        );
        final prevTailProvider = MihonNativeImageProvider(
          sourceId: '42',
          url: prevTailUrl,
          pool: 'reader',
          maxWidth: decodeWidth,
          cacheManager: DownloadAwareCacheManager.instance,
        );
        expect(
          PaintingBinding.instance.imageCache.statusForKey(p2Provider).keepAlive,
          isTrue,
          reason: 'Immediate +2 page should be decoded into ImageCache on page 0',
        );
        expect(
          PaintingBinding.instance.imageCache.statusForKey(p3Provider).keepAlive,
          isFalse,
          reason: 'Distant +3 page should stay disk-only while on page 0',
        );
        expect(
          PaintingBinding.instance.imageCache
              .statusForKey(prevTailProvider)
              .keepAlive,
          isFalse,
          reason:
              'Previous-chapter tail should stay disk-only on forward page 0 open',
        );

        // Advance to Page 1 -> Page 3 enters immediate (+2) decode window and
        // promotes from local disk into ImageCache with zero duplicate IPC.
        final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
        state.debugJumpToPage(1);
        await tester.pump(const Duration(milliseconds: 100));
        // Pump initial prefs + page list load, then let real ImmutableBuffer
        // decodes complete so Page 0 settles and _prefetchQueue drains +2/+3.
        for (var round = 0; round < 4; round++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 40));
          });
        }
        await tester.pump(const Duration(milliseconds: 100));

        final p3FetchesAfter = fake.calls
            .where((c) =>
                c.method == 'fetchImageToFile' &&
                (c.arguments as Map)['url'] == p3Url)
            .length;
        expect(
          p3FetchesAfter,
          1,
          reason:
              'Promoting disk-warmed page +3 to RAM must reuse remembered disk path with zero duplicate IPC',
        );
        expect(
          PaintingBinding.instance.imageCache.statusForKey(p3Provider).keepAlive,
          isTrue,
          reason:
              'Page +3 must be promoted into ImageCache once it enters the immediate +2 window',
        );
      },
    );
  });
}
