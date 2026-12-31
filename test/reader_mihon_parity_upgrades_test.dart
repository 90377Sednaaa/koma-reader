import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_image_decode.dart';
import 'package:koma/screens/reader/reader_prefetch_queue.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/screens/reader/tall_strip_splitter.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_native_image_provider.dart';

import 'helpers/fake_mihon_channel.dart';

class _TrackingBookmarkStore extends BookmarkStore {
  final List<Bookmark> upserts = [];

  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    upserts.add(bookmark);
  }

  @override
  Future<void> deleteBookmark(String key) async {}
}

class _TestPngImageProvider extends ImageProvider<_TestPngImageProvider> {
  const _TestPngImageProvider(this.image);

  final ui.Image image;

  @override
  Future<_TestPngImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_TestPngImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _TestPngImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _TestPngImageProvider && identical(other.image, image));

  @override
  int get hashCode => identityHashCode(image);
}

class _MultiPageSource extends ChapterSource {
  @override
  String get id => 'test_mihon_parity';
  @override
  String get name => 'Test Mihon Parity';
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
          number: 1.0,
          title: 'Chapter 1',
          publishedAt: DateTime(2026, 1, 1),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => List.generate(
        10,
        (i) => 'https://example.com/p$i.jpg',
      );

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

final Uint8List _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
  'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MihonExtensionService.debugMockAndroid = false;
    MihonNativeImageProvider.clearResolvedPaths();
    TallStripCache.clear();
  });

  tearDown(() {
    MihonExtensionService.debugMockAndroid = false;
    MihonNativeImageProvider.clearResolvedPaths();
    TallStripCache.clear();
  });

  group('Mihon scrub window cancellation', () {
    test('ReaderPrefetchQueue.onWindowJump fires only on jumps > 2 pages', () {
      final jumps = <(int, Set<String>)>[];
      final queue = ReaderPrefetchQueue(
        loader: (_) async {},
        onWindowJump: (anchor, keep) => jumps.add((anchor, keep)),
      );

      // Small sequential steps (<= 2 pages) must not trigger scrub cancel.
      queue.schedule(
        anchorIndex: 1,
        requests: const [
          PrefetchRequest(pageIndex: 2, url: 'https://img/p2.jpg'),
        ],
      );
      queue.schedule(
        anchorIndex: 3,
        requests: const [
          PrefetchRequest(pageIndex: 4, url: 'https://img/p4.jpg'),
        ],
      );
      expect(jumps, isEmpty);

      // Slider scrub jump (> 2 pages) fires with the new protected window.
      queue.schedule(
        anchorIndex: 25,
        requests: const [
          PrefetchRequest(pageIndex: 26, url: 'https://img/p26.jpg'),
          PrefetchRequest(pageIndex: 27, url: 'https://img/p27.jpg'),
        ],
      );
      expect(jumps, hasLength(1));
      expect(jumps.single.$1, 25);
      expect(
        jumps.single.$2,
        {'https://img/p26.jpg', 'https://img/p27.jpg'},
      );
      queue.dispose();
    });

    test('MihonExtensionService.cancelImageFetches forwards keepUrls when provided',
        () async {
      MihonExtensionService.debugMockAndroid = true;
      final fake = FakeMihonChannel(channelName: 'koma/mihon_keepurls_test');
      addTearDown(fake.dispose);
      fake.responses['cancelImageFetches'] = true;

      final service = MihonExtensionService(
        channel: MethodChannel(fake.channelName),
      );
      await service.cancelImageFetches(
        tag: 'mihon_7:ch1',
        keepUrls: const ['https://cdn.example.com/p25.jpg'],
      );
      expect(fake.calls, hasLength(1));
      expect(fake.calls.single.method, 'cancelImageFetches');
      expect(
        fake.calls.single.arguments,
        equals({
          'tag': 'mihon_7:ch1',
          'keepUrls': ['https://cdn.example.com/p25.jpg'],
        }),
      );
    });
  });

  group('On-demand crisp high-res zoom upgrade', () {
    test('buildReaderHighResZoomProvider upgrades bounded providers and skips unbounded/memory',
        () {
      const nativeBounded = MihonNativeImageProvider(
        sourceId: '1',
        url: 'https://example.com/p1.jpg',
        maxWidth: 1620,
      );
      final upgradedNative = buildReaderHighResZoomProvider(nativeBounded);
      expect(upgradedNative, isA<MihonNativeImageProvider>());
      expect(
        (upgradedNative! as MihonNativeImageProvider).maxWidth,
        kReaderHighResZoomMaxWidth,
      );

      const nativeUnbounded = MihonNativeImageProvider(
        sourceId: '1',
        url: 'https://example.com/p1.jpg',
      );
      expect(buildReaderHighResZoomProvider(nativeUnbounded), isNull);

      final resizedNet = ResizeImage.resizeIfNeeded(
        1620,
        null,
        const CachedNetworkImageProvider('https://example.com/p2.jpg'),
      );
      final upgradedNet = buildReaderHighResZoomProvider(resizedNet);
      expect(upgradedNet, isA<ResizeImage>());
      expect((upgradedNet! as ResizeImage).width, kReaderHighResZoomMaxWidth);

      expect(buildReaderHighResZoomProvider(MemoryImage(_png1x1)), isNull);
    });

    testWidgets('MangaPageCanvas upgrades Image provider when settled >= 1.75x and reverts at 1.0x without blink',
        (tester) async {
      final testImage = (await tester.runAsync(
        () => createTestImage(width: 2, height: 2),
      ))!;
      addTearDown(testImage.dispose);

      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);
      final bounded = ResizeImage.resizeIfNeeded(
        1620,
        null,
        _TestPngImageProvider(testImage),
      );
      var loadingBuilderCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MangaPageCanvas(
              imageProvider: bounded,
              controller: ctrl,
              loadingBuilder: (_, _) {
                loadingBuilderCalls++;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();

      Image currentImage() => tester.widget<Image>(find.byType(Image).first);
      expect((currentImage().image as ResizeImage).width, 1620);
      final callsBeforeZoom = loadingBuilderCalls;

      // Zoom past threshold and allow 180ms settle timer + off-widget decode to complete.
      ctrl.setTransform(
        zoom: 2.2,
        offset: Offset.zero,
        viewportSize: const Size(400, 800),
      );
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump();
      expect(
        (currentImage().image as ResizeImage).width,
        kReaderHighResZoomMaxWidth,
      );
      expect(
        loadingBuilderCalls,
        callsBeforeZoom,
        reason: 'High-res upgrade must pre-decode off-widget without flashing loadingBuilder',
      );

      // Zoom back to 1.0x -> immediately reverts to bounded provider without blink.
      ctrl.reset();
      await tester.pump();
      expect((currentImage().image as ResizeImage).width, 1620);
      expect(loadingBuilderCalls, callsBeforeZoom);
    });
  });

  group('Vertical tall-strip IPC skip for standard-height pages', () {
    testWidgets('TallStripAwareImage skips native sliceTallImage when intrinsic height <= 4096',
        (tester) async {
      MihonExtensionService.debugMockAndroid = true;
      var sliceCalls = 0;
      const imageRegionChannel = MethodChannel('koma/image_region');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(imageRegionChannel, (call) async {
        if (call.method == 'sliceTallImage') sliceCalls++;
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(imageRegionChannel, null);
      });

      const url = 'https://cdn.example.com/normal_page.jpg';
      MihonNativeImageProvider.recordIntrinsicSizeForTesting(
        url,
        const Size(1080, 1600),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TallStripAwareImage(
              url: url,
              cacheManager: null,
              headers: null,
              nativeSourceId: '42',
              fallback: SizedBox(width: 200, height: 300),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(sliceCalls, 0);
      expect(TallStripCache.containsFiles(url), isTrue);
      expect(TallStripCache.peekFiles(url), isNull);
    });
  });

  group('Mihon reader chrome, progress debounce & fling brake', () {
    testWidgets('manual page swipe auto-hides the reader HUD immediately',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'reader_mode_S1': ReaderMode.ltr.name,
      });

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _TrackingBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<BookmarkProvider>.value(
          value: bookmarks,
          child: MaterialApp(
            home: ReaderScreen(
              source: _MultiPageSource(),
              entry: const SourceEntry(
                sourceId: 'test_mihon_parity',
                key: 'S1',
                title: 'Test Title',
                coverUrl: '',
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      // Tap center to reveal overlay.
      await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(state.debugOverlayVisible, isTrue);

      // Manually drag to turn a page -> HUD dismisses immediately without
      // waiting for the 3-second auto-hide timer.
      await tester.drag(find.byType(MangaPagedViewer), const Offset(-260, 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.debugOverlayVisible, isFalse);
    });

    testWidgets('intermediate page turns use 2s trailing debounce instead of dropping saves',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'reader_mode_S2': ReaderMode.ltr.name,
      });

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _TrackingBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<BookmarkProvider>.value(
          value: bookmarks,
          child: MaterialApp(
            home: ReaderScreen(
              source: _MultiPageSource(),
              entry: const SourceEntry(
                sourceId: 'test_mihon_parity',
                key: 'S2',
                title: 'Test Title',
                coverUrl: '',
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Initial open wrote page 0.
      expect(bookmarks.progressFor('mdS2')?.page, 0);

      // Swipe forward twice quickly (to page 2).
      await tester.fling(
        find.byType(MangaPagedViewer),
        const Offset(-300, 0),
        1800,
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.fling(
        find.byType(MangaPagedViewer),
        const Offset(-300, 0),
        1800,
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.debugPageIndex, 2);

      // Still inside the 2s debounce window: no mid-reading SQLite write yet.
      expect(bookmarks.progressFor('mdS2')?.page, 0);

      // After the 2s trailing debounce fires, page 2 is persisted cleanly
      // (previously dropped by the leading-edge 3s throttle).
      await tester.pump(const Duration(milliseconds: 2200));
      expect(bookmarks.progressFor('mdS2')?.page, 2);
    });

    testWidgets('tapping during a vertical ballistic fling brakes scroll without opening HUD',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _TrackingBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<BookmarkProvider>.value(
          value: bookmarks,
          child: MaterialApp(
            home: ReaderScreen(
              source: _MultiPageSource(),
              entry: const SourceEntry(
                sourceId: 'test_mihon_parity',
                key: 'S3',
                title: 'Test Title',
                coverUrl: '',
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.debugOverlayVisible, isFalse);

      // Start a strong vertical fling and tap mid-coast (50ms later) to brake.
      await tester.fling(find.byType(ListView), const Offset(0, -350), 2500);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(tester.getCenter(find.byType(ListView)));
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        state.debugOverlayVisible,
        isFalse,
        reason: 'Braking a coasting vertical fling must not pop open the HUD',
      );
    });
  });
}
