import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/foreground_task_notification_manager.dart';
import 'package:koma/services/koma_image_caches.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/widgets/cover_image.dart';

import 'helpers/fake_mihon_channel.dart';

class _StubDownloadSource extends ChapterSource {
  @override
  String get id => 'stub_dl';
  @override
  String get name => 'Stub';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [
        'https://cdn.example/1.jpg',
        'https://cdn.example/2.jpg',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requestCount++;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    KomaImageCaches.clearCoverVersionsForTesting();
  });

  group('Android Koma notification small icon', () {
    test('ic_stat_koma.xml is a monochrome transparent vector and wired in manifest',
        () {
      final vectorFile =
          File('android/app/src/main/res/drawable/ic_stat_koma.xml');
      expect(vectorFile.existsSync(), isTrue);
      final vectorXml = vectorFile.readAsStringSync();
      expect(vectorXml, contains('<vector'));
      expect(vectorXml, contains('android:fillColor="#FFFFFFFF"'));
      expect(vectorXml, contains('M 160,342'));

      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(
        manifest,
        contains(
          'android:name="${ForegroundTaskNotificationManager.notificationIconMetaDataName}"',
        ),
      );
      expect(manifest, contains('android:resource="@drawable/ic_stat_koma"'));
    });
  });

  group('DownloadService free-space guard (§4.2)', () {
    test('refuses download cleanly below 200 MB with zero partial files left on disk',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('koma_dl_low_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      var fetchCalls = 0;
      final store = DownloadStore();
      final service = DownloadService(
        store: store,
        root: tempDir,
        delay: (_) async {},
        availableSpaceProvider: (_) async => 100 * 1024 * 1024, // 100 MB < 200 MB
        fetcher: (url, headers) async {
          fetchCalls++;
          return Uint8List.fromList([1, 2, 3, 4]);
        },
      );
      addTearDown(service.dispose);
      await service.initialize();

      const entry = SourceEntry(
        sourceId: 'stub_dl',
        key: 'manga-1',
        title: 'Test Manga',
        coverUrl: '',
      );
      const chapter = Chapter(id: 'ch-1', number: 1.0, title: 'Ch. 1');

      await service.enqueue(
        'mdmanga-1',
        _StubDownloadSource(),
        entry,
        const [chapter],
      );
      await service.onIdle;

      expect(fetchCalls, 0, reason: 'must refuse before fetching any page');
      expect(
        service.statusFor('mdmanga-1', 'ch-1'),
        DownloadTaskStatus.failed,
      );
      expect(
        service.failureMessage('mdmanga-1', 'ch-1'),
        contains('Insufficient storage space'),
      );
      expect(service.lastErrorMessage, contains('100 MB available'));
      // Zero partial files or chapter directories created on disk.
      expect(tempDir.listSync(recursive: true), isEmpty);
    });

    test('allows download when volume free space is unknown (-1)', () async {
      final tempDir = Directory.systemTemp.createTempSync('koma_dl_unk_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = DownloadStore();
      final service = DownloadService(
        store: store,
        root: tempDir,
        delay: (_) async {},
        availableSpaceProvider: (_) async => -1,
        fetcher: (url, headers) async => Uint8List.fromList([9, 8, 7, 6]),
      );
      addTearDown(service.dispose);
      await service.initialize();

      const entry = SourceEntry(
        sourceId: 'stub_dl',
        key: 'manga-2',
        title: 'Test Manga 2',
        coverUrl: '',
      );
      const chapter = Chapter(id: 'ch-1', number: 1.0, title: 'Ch. 1');

      await service.enqueue(
        'mdmanga-2',
        _StubDownloadSource(),
        entry,
        const [chapter],
      );
      await service.onIdle;

      expect(
        service.statusFor('mdmanga-2', 'ch-1'),
        DownloadTaskStatus.downloaded,
      );
      expect(service.failureMessage('mdmanga-2', 'ch-1'), isNull);
    });

    test('projected requirement scales past 200 MB for huge chapters', () {
      final tempDir = Directory.systemTemp.createTempSync('koma_dl_proj_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final service = DownloadService(
        store: DownloadStore(),
        root: tempDir,
        deferInit: true,
      );
      addTearDown(service.dispose);

      expect(
        service.requiredBytesForChapter(20),
        DownloadService.minFreeDiskBytes,
      );
      expect(
        service.requiredBytesForChapter(1000),
        greaterThan(DownloadService.minFreeDiskBytes),
      );
    });
  });

  group('Throttled startup extension update check (§4.1)', () {
    late FakeMihonChannel fake;

    setUp(() {
      MihonExtensionService.debugMockAndroid = true;
      fake = FakeMihonChannel();
    });

    tearDown(() {
      MihonExtensionService.debugMockAndroid = false;
      fake.dispose();
    });

    test('checks once per 12h, detects pinned-repo updates, and skips within throttle window',
        () async {
      const repoUrl = 'https://repo-a.example/index.min.json';
      fake.responses['listExtensions'] = [
        {
          'name': 'Tachiyomi: Sample',
          'pkg': 'eu.kanade.tachiyomi.extension.en.sample',
          'version': '1.4.1',
          'code': 10,
          'lang': 'en',
          'nsfw': false,
          'sources': [
            {
              'id': '101',
              'name': 'Sample',
              'lang': 'en',
              'baseUrl': 'https://sample.example',
            }
          ],
        }
      ];

      final repoPayload = jsonEncode([
        {
          'name': 'Tachiyomi: Sample',
          'pkg': 'eu.kanade.tachiyomi.extension.en.sample',
          'apk': 'sample-v1.4.2.apk',
          'lang': 'en',
          'code': 11,
          'version': '1.4.2',
          'nsfw': 0,
          'sources': [
            {
              'id': '101',
              'name': 'Sample',
              'lang': 'en',
              'baseUrl': 'https://sample.example',
            }
          ],
        }
      ]);

      final adapter = _FakeHttpAdapter((options) async {
        return ResponseBody.fromString(
          repoPayload,
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      final dio = Dio()..httpClientAdapter = adapter;

      final service = MihonExtensionService(dio: dio);
      await service.initialize();
      await service.addRepository(repoUrl);

      final t0 = DateTime.utc(2026, 12, 7, 10, 0);
      final ranFirst = await service.checkForUpdatesIfDue(now: () => t0);
      expect(ranFirst, isTrue);
      expect(service.pendingUpdateCount, 1);
      expect(service.installed.single.hasUpdate, isTrue);
      final callsAfterFirst = adapter.requestCount;

      // 1 hour later -> throttled (no network fetch)
      final ranSoon = await service.checkForUpdatesIfDue(
        now: () => t0.add(const Duration(hours: 1)),
      );
      expect(ranSoon, isFalse);
      expect(adapter.requestCount, callsAfterFirst);

      // 13 hours later -> due again
      final ranLater = await service.checkForUpdatesIfDue(
        now: () => t0.add(const Duration(hours: 13)),
      );
      expect(ranLater, isTrue);
      expect(adapter.requestCount, greaterThan(callsAfterFirst));
    });
  });

  group('Versioned cover cache keys & single-flight dedupe (§4.5, §4.6)', () {
    test('versionedCoverKey and invalidateCover update CoverImage cacheKey',
        () async {
      const url = 'https://cdn.example/cover.jpg';
      expect(KomaImageCaches.versionedCoverKey(url), url);
      expect(
        KomaImageCaches.versionedCoverKey(
          url,
          version: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ),
        '$url;1700000000000',
      );

      final v1 = KomaImageCaches.invalidateCover(url);
      expect(v1, 1);
      expect(KomaImageCaches.versionedCoverKey(url), '$url;1');
    });

    testWidgets('CoverImage forwards versioned cacheKey to CachedNetworkImage',
        (tester) async {
      const url = 'https://cdn.example/cover-widget.jpg';
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: CoverImage(
            url: url,
            width: 120,
            height: 180,
            cacheVersion: 42,
          ),
        ),
      ));
      final img = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(img.cacheKey, '$url;42');
    });

    test('dedupeRequest shares one in-flight future across concurrent callers',
        () async {
      var runs = 0;
      final gate = Completer<String>();
      final futures = List.generate(
        8,
        (_) => KomaImageCaches.dedupeRequest<String>('cover:abc', () {
          runs++;
          return gate.future;
        }),
      );
      expect(runs, 1);
      gate.complete('ok');
      final results = await Future.wait(futures);
      expect(results, List.filled(8, 'ok'));

      // Subsequent call after completion starts a fresh fetch.
      final second = await KomaImageCaches.dedupeRequest<String>(
        'cover:abc',
        () async {
          runs++;
          return 'fresh';
        },
      );
      expect(runs, 2);
      expect(second, 'fresh');
    });
  });
}
