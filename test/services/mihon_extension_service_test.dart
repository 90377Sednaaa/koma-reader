import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/mihon/mihon_memo_store.dart';
import 'package:koma/services/update_notification_service.dart';

import '../helpers/fake_mihon_channel.dart';

class _FakeByteAdapter implements HttpClientAdapter {
  final List<int> responseBytes;
  _FakeByteAdapter(this.responseBytes);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      responseBytes,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Serves [body] with a forged `content-length` header. The body itself is
/// sized by the caller (typically big enough to pass an on-disk size check),
/// so a test can prove the DECLARED length alone is what rejected the
/// download.
class _DeclaredLengthAdapter implements HttpClientAdapter {
  _DeclaredLengthAdapter(this.body, {required this.declaredLength});

  final List<int> body;
  final int declaredLength;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/vnd.android.package-archive'],
        Headers.contentLengthHeader: [declaredLength.toString()],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Streams one chunk of [body] then fails mid-copy, like a dropped connection
/// while the APK is still downloading. The declared length is larger than what
/// ever arrives, so only the failure itself can end the download.
class _MidCopyFailAdapter implements HttpClientAdapter {
  _MidCopyFailAdapter(this.body);

  final List<int> body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final controller = StreamController<Uint8List>();
    controller.add(Uint8List.fromList(body.sublist(0, 1024)));
    controller.addError(const SocketException('connection reset mid-copy'));
    unawaited(controller.close());
    return ResponseBody(
      controller.stream,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/vnd.android.package-archive'],
        Headers.contentLengthHeader: [(body.length + 1024).toString()],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Records every requested URL and serves [body], so a test can prove a
/// download attempt happened (or, for the retired silent fallback, that none
/// did).
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.body);

  final List<int> body;

  /// Requested URLs, in order.
  final List<String> requested = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requested.add(options.uri.toString());
    return ResponseBody.fromBytes(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/vnd.android.package-archive'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Serves different bytes per URL so a multi-repository fetch can be tested
/// deterministically. A route may also be an `int` HTTP status (simulating a
/// failing repository) or a [DioException] to throw as-is.
class _RoutingByteAdapter implements HttpClientAdapter {
  _RoutingByteAdapter(this.routes);

  final Map<String, Object> routes;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final route = routes[options.uri.toString()];
    if (route == null) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    if (route is DioException) throw route;
    if (route is int) {
      throw DioException(
        requestOptions: options,
        response: Response<void>(requestOptions: options, statusCode: route),
        type: DioExceptionType.badResponse,
      );
    }
    return ResponseBody.fromBytes(
      route as List<int>,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Memo store whose [load] throws for the first [failures] calls, simulating
/// the platform failure that makes `MihonExtensionService.initialize()` fail
/// (the real store never throws - this fake exercises the service's catch).
class _FailingMemoStore extends MihonMemoStore {
  int failures = 0;

  /// Number of times [load] was entered, including the constructor's
  /// fire-and-forget warm load.
  int loadAttempts = 0;

  @override
  Future<void> load() async {
    loadAttempts++;
    if (failures > 0) {
      failures--;
      throw const SocketException('forced initialize failure');
    }
    await super.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MihonExtensionModel', () {
    test('parses extension from repository index.min.json entry', () {
      final json = {
        'name': 'Asura Scans',
        'pkg': 'eu.kanade.tachiyomi.extension.en.asurascans',
        'apk': 'tachiyomi-en.asurascans-v1.4.52.apk',
        'lang': 'en',
        'code': 52,
        'version': '1.4.52',
        'nsfw': 0,
        'sources': [
          {
            'id': '2499283573021220255',
            'name': 'Asura Scans',
            'baseUrl': 'https://asuracomic.net',
            'lang': 'en',
          }
        ],
      };

      final ext = MihonExtension.fromJson(json);
      expect(ext.name, 'Asura Scans');
      expect(ext.pkg, 'eu.kanade.tachiyomi.extension.en.asurascans');
      expect(ext.apk, 'tachiyomi-en.asurascans-v1.4.52.apk');
      expect(ext.lang, 'en');
      expect(ext.versionCode, 52);
      expect(ext.versionName, '1.4.52');
      expect(ext.isNsfw, false);
      expect(ext.sources.length, 1);
      expect(ext.sources.first.id, '2499283573021220255');
      expect(ext.sources.first.name, 'Asura Scans');
      expect(ext.sources.first.baseUrl, 'https://asuracomic.net');
    });

    test('parses dynamic filter models correctly', () {
      final filtersJson = [
        {
          'type': 'select',
          'name': 'Sort By',
          'values': ['Popularity', 'Latest', 'Rating'],
          'state': 1,
        },
        {
          'type': 'tristate',
          'name': 'Action',
          'state': 1,
        },
        {
          'type': 'checkbox',
          'name': 'Completed',
          'state': true,
        },
        {
          'type': 'text',
          'name': 'Author',
          'state': 'Oda',
        },
        {
          'type': 'sort',
          'name': 'Order',
          'values': ['Title', 'Date Added'],
          'state': {'index': 1, 'ascending': false},
        },
      ];

      final filters = filtersJson.map(MihonFilter.fromJson).toList();
      expect(filters.length, 5);

      final select = filters[0] as MihonFilterSelect;
      expect(select.name, 'Sort By');
      expect(select.values, ['Popularity', 'Latest', 'Rating']);
      expect(select.state, 1);

      final tristate = filters[1] as MihonFilterTriState;
      expect(tristate.name, 'Action');
      expect(tristate.state, 1);
      tristate.cycle();
      expect(tristate.state, 2);

      final checkbox = filters[2] as MihonFilterCheckBox;
      expect(checkbox.name, 'Completed');
      expect(checkbox.state, true);

      final text = filters[3] as MihonFilterText;
      expect(text.name, 'Author');
      expect(text.state, 'Oda');

      final sort = filters[4] as MihonFilterSort;
      expect(sort.name, 'Order');
      expect(sort.values, ['Title', 'Date Added']);
      expect(sort.selectedIndex, 1);
      expect(sort.ascending, false);
    });
  });

  group('MihonExtensionService', () {
    late MihonExtensionService service;
    final List<MethodCall> methodCalls = [];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      methodCalls.clear();

      const channel = MethodChannel('koma/mihon_extension');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        methodCalls.add(call);
        switch (call.method) {
          case 'listExtensions':
            return [
              {
                'pkg': 'eu.kanade.tachiyomi.extension.en.asurascans',
                'name': 'Asura Scans',
                'versionName': '1.4.52',
                'versionCode': 52,
                'apkSize': 1024,
                'nsfw': 0,
                'sources': [
                  {
                    'id': '2499283573021220255',
                    'name': 'Asura Scans',
                    'lang': 'en',
                    'baseUrl': 'https://asuracomic.net',
                  }
                ],
              }
            ];
          case 'getPopular':
            return {
              'entries': [
                {
                  'url': '/series/solo-leveling',
                  'title': 'Solo Leveling',
                  'thumbnail_url': 'https://asuracomic.net/cover.jpg',
                  'author': 'Chugong',
                  'description': 'Hunter Sung Jinwoo...',
                  'genre': 'Action, Fantasy',
                  'status': 2,
                  'sourceId': '2499283573021220255',
                }
              ],
              'hasMore': true,
            };
          default:
            return null;
        }
      });

      service = MihonExtensionService();
      await service.initialize();
    });

    test('initialize alone loads installed extensions with one listExtensions call', () async {
      // The platform guard otherwise skips the channel on the test host.
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);
      methodCalls.clear();
      final testService = MihonExtensionService();
      await testService.initialize();

      expect(
        methodCalls.where((c) => c.method == 'listExtensions'),
        hasLength(1),
        reason: 'main.dart relies on initialize() to populate installed',
      );
      expect(testService.installed, hasLength(1));
      expect(testService.installed.first.sources, hasLength(1));
    });

    test('initializes with empty repositories and manages user-added repos & search inclusions', () async {
      expect(service.repositories, isEmpty);

      await service.addRepository('https://example.com/index.min.json');
      expect(service.repositories, contains('https://example.com/index.min.json'));

      await service.removeRepository('https://example.com/index.min.json');
      expect(service.repositories, isEmpty);

      expect(service.isIncludedInGlobalSearch('2499283573021220255'), true);
      await service.setIncludedInGlobalSearch('2499283573021220255', false);
      expect(service.isIncludedInGlobalSearch('2499283573021220255'), false);
    });

    test('loads installed extensions and proxies calls over method channel', () async {
      final popular = await service.getPopular('2499283573021220255', page: 1);
      expect(popular['hasMore'], true);
      final entries = popular['entries'] as List;
      expect(entries.length, 1);
      expect(entries.first['title'], 'Solo Leveling');
    });

    test('MihonSourceAdapter returns empty for recentlyAdded to prevent duplicate home rails', () async {
      final adapter = MihonSourceAdapter(
        service: service,
        sourceId: '2499283573021220255',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
      );
      final page = await adapter.discover(feed: SourceFeed.recentlyAdded);
      expect(page.entries, isEmpty);
      expect(page.hasMore, false);
    });

    test('fetchRepository safely decodes raw bytes from text/plain responses', () async {
      final jsonPayload = jsonEncode([
        {
          'name': 'TuMangaOnline',
          'pkg': 'eu.kanade.tachiyomi.extension.es.tumanga',
          'apk': 'https://example.com/tumanga.apk',
          'lang': 'es',
          'code': 40,
          'version': '2.0.0',
          'nsfw': 0,
          'sources': [],
        }
      ]);

      final dio = Dio()..httpClientAdapter = _FakeByteAdapter(utf8.encode(jsonPayload));
      final testService = MihonExtensionService(dio: dio);
      await testService.addRepository('https://example.com/index.min.json');

      final result = await testService.fetchRepository();
      final extensions = result.extensions;
      expect(extensions, hasLength(1));
      expect(extensions.first.name, 'TuMangaOnline');
      expect(extensions.first.pkg, 'eu.kanade.tachiyomi.extension.es.tumanga');
      expect(extensions.first.lang, 'es');
      expect(result.errors, isEmpty);
    });
  });

  group('initialize latch', () {
    // initialize()'s only throwing steps are the SharedPreferences instance
    // read and the injectable memo-store load; loadInstalled() swallows
    // channel errors by design. The prefs instance read cannot be poisoned
    // through the package's public test API, so the failing step here is a
    // memo store subclass that throws N times - the same catch path a real
    // prefs failure takes.
    test('a failed initialize does not latch; the next call retries', () async {
      SharedPreferences.setMockInitialValues({});
      final store = _FailingMemoStore();
      final service = MihonExtensionService(memoStore: store);
      // The constructor's fire-and-forget warm load consumed its attempt
      // synchronously (the override throws only after `failures` is raised).
      store.failures = 1;
      final attemptsBefore = store.loadAttempts;

      await service.initialize();

      expect(store.loadAttempts, greaterThan(attemptsBefore),
          reason: 'initialize must run the memo load to fail on it');
      expect(service.isInitialized, isFalse,
          reason: 'a failed initialize must not latch');
      expect(service.repositories, isEmpty,
          reason: 'the failed attempt left the empty default state in place');

      // Heal the failure and persist a custom repo, then retry: the body
      // must re-run (picking the repo up) instead of returning early.
      store.failures = 0;
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': ['https://custom.example/index.pb'],
      });

      await service.initialize();

      expect(service.isInitialized, isTrue);
      expect(service.repositories, contains('https://custom.example/index.pb'),
          reason: 'the retry re-read preferences and applied them');
      expect(store.loadAttempts, greaterThan(attemptsBefore + 1),
          reason: 'the retry re-ran the body instead of returning early');
    });
  });

  group('Extension load failures', () {
    test('parses the extension API version and the native load error', () {
      final ext = MihonExtension.fromJson({
        'pkg': 'eu.kanade.tachiyomi.extension.all.sampleext',
        'name': 'Sample Ext',
        'versionName': '1.6.1',
        'versionCode': 106001,
        'extensionLib': '1.6',
        'sources': <Map<String, dynamic>>[],
        'sourcesError': 'NoClassDefFoundError: kotlin/jvm/internal/Intrinsics',
      });

      expect(ext.extensionLib, '1.6');
      expect(ext.isApi16, isTrue);
      expect(ext.hasLoadFailure, isTrue);
      expect(ext.sourcesError, contains('NoClassDefFoundError'));
      expect(ext.sources, isEmpty);
    });

    test('a blank sourcesError is not a failure', () {
      final ext = MihonExtension.fromJson({
        'pkg': 'p',
        'name': 'n',
        'versionName': '1',
        'versionCode': 1,
        'sourcesError': '   ',
      });

      expect(ext.sourcesError, isNull);
      expect(ext.hasLoadFailure, isFalse);
    });

    test('copyWith can clear a previous load error', () {
      const failed = MihonExtension(
        pkg: 'p',
        name: 'n',
        versionName: '1',
        versionCode: 1,
        sourcesError: 'boom',
      );

      expect(failed.copyWith(sourcesError: '').sourcesError, isNull);
      expect(failed.copyWith().sourcesError, 'boom');
    });

    test('backfills cached sources and preserves the native error', () {
      final cache = <String, List<MihonSourceInfo>>{
        'eu.kanade.tachiyomi.extension.all.sampleext': const [
          MihonSourceInfo(
            id: '4638673959522768501',
            name: 'Sample Ext',
            lang: 'af',
            baseUrl: 'https://sample.example',
          ),
        ],
      };

      final merged = mergeInstalledExtensions([
        {
          'pkg': 'eu.kanade.tachiyomi.extension.all.sampleext',
          'name': 'Sample Ext',
          'versionName': '1.6.1',
          'versionCode': 106001,
          'extensionLib': '1.6',
          'sources': <Map<String, dynamic>>[],
          'sourcesError': 'No sources produced by sample.source.Generated',
        }
      ], cache);

      final ext = merged.extensions.single;
      expect(ext.sources, hasLength(1));
      expect(ext.sources.single.id, '4638673959522768501');
      expect(ext.sourcesError, isNotNull);
      expect(ext.extensionLib, '1.6');
      expect(merged.discoveredSources, isFalse);
    });

    test('records native sources into the cache', () {
      final cache = <String, List<MihonSourceInfo>>{};
      final merged = mergeInstalledExtensions([
        {
          'pkg': 'pkg.a',
          'name': 'A',
          'versionName': '1',
          'versionCode': 1,
          'sources': [
            {'id': '1', 'name': 'A', 'lang': 'en', 'baseUrl': 'https://a.test'}
          ],
        }
      ], cache);

      expect(merged.discoveredSources, isTrue);
      expect(merged.extensions.single.sources, hasLength(1));
      expect(cache['pkg.a'], hasLength(1));
    });

    test('prunes uninstalled package from source cache', () async {
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);

      final channel = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(const MethodChannel('koma/mihon_extension'), (call) async {
        if (call.method == 'uninstallExtension') return true;
        if (call.method == 'listExtensions') return [];
        return null;
      });

      final service = MihonExtensionService();
      await service.initialize();
      final success = await service.uninstall('pkg.a');
      expect(success, isTrue);
    });

    test('uninstall immediately purges package from installed list and notifies', () async {
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);

      var uninstalledCalled = false;
      final channel = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(const MethodChannel('koma/mihon_extension'), (call) async {
        if (call.method == 'uninstallExtension') {
          uninstalledCalled = true;
          return true;
        }
        if (call.method == 'listExtensions') {
          return [
            {
              'pkg': 'pkg.to.keep',
              'name': 'Keep Me',
              'versionName': '1.0',
              'versionCode': 1,
              'sources': [],
            }
          ];
        }
        return null;
      });

      final service = MihonExtensionService();
      await service.initialize();
      await service.loadInstalled();
      expect(service.installed, hasLength(1));

      var notified = false;
      service.addListener(() => notified = true);

      final ok = await service.uninstall('pkg.to.keep');
      expect(ok, isTrue);
      expect(uninstalledCalled, isTrue);
      expect(service.installed, isEmpty);
      expect(notified, isTrue);
      expect(service.lastUninstallError, isNull);
    });

    test('a failed native deletion keeps the card and reports why', () async {
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);

      final channel = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(const MethodChannel('koma/mihon_extension'), (call) async {
        if (call.method == 'listExtensions') {
          return [
            {
              'pkg': 'pkg.a',
              'name': 'A',
              'versionName': '1',
              'versionCode': 1,
              'sources': [],
            }
          ];
        }
        if (call.method == 'uninstallExtension') return false;
        return null;
      });

      final service = MihonExtensionService();
      await service.initialize();
      expect(service.installed, hasLength(1));

      final ok = await service.uninstall('pkg.a');
      expect(ok, isFalse);
      expect(service.installed, hasLength(1), reason: 'the APK is still on disk');
      expect(service.lastUninstallError, contains('pkg.a'));
    });

    test('a channel error during uninstall keeps the card', () async {
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);

      final channel = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(const MethodChannel('koma/mihon_extension'), (call) async {
        if (call.method == 'listExtensions') {
          return [
            {
              'pkg': 'pkg.b',
              'name': 'B',
              'versionName': '1',
              'versionCode': 1,
              'sources': [],
            }
          ];
        }
        if (call.method == 'uninstallExtension') {
          throw PlatformException(code: 'delete_failed', message: 'Delete failed');
        }
        return null;
      });

      final service = MihonExtensionService();
      await service.initialize();

      final ok = await service.uninstall('pkg.b');
      expect(ok, isFalse);
      expect(service.installed, hasLength(1));
      expect(service.lastUninstallError, contains('Delete failed'));
    });
  });

  group('Repository discovery', () {
    const primaryRepo = 'https://primary.example/index.min.json';
    const customRepo = 'https://custom.example/index.pb';

    List<int> repoJson(List<Map<String, dynamic>> entries) =>
        utf8.encode(jsonEncode(entries));

    MihonExtensionService serviceWithRoutes(Map<String, Object> routes) {
      final dio = Dio()..httpClientAdapter = _RoutingByteAdapter(routes);
      return MihonExtensionService(dio: dio);
    }

    test('reads every configured repository and lets the first repo win',
        () async {
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, customRepo],
      });

      final service = serviceWithRoutes({
        primaryRepo: repoJson([
          {'name': 'Primary Asura', 'pkg': 'pkg.asura', 'code': 2, 'version': '2.0'},
          {'name': 'Only Primary', 'pkg': 'pkg.default', 'code': 1, 'version': '1.0'},
        ]),
        customRepo: repoJson([
          {'name': 'Custom Asura', 'pkg': 'pkg.asura', 'code': 9, 'version': '9.0'},
          {'name': 'Only Custom', 'pkg': 'pkg.custom', 'code': 1, 'version': '1.0'},
        ]),
      });
      await service.initialize();

      final result = await service.fetchRepository();
      expect(result.errors, isEmpty);
      expect(
        result.extensions.map((e) => e.pkg),
        ['pkg.asura', 'pkg.default', 'pkg.custom'],
      );
      expect(result.extensions.first.name, 'Primary Asura');
      expect(result.hasErrors, isFalse);
    });

    test('keeps the surviving repository when another returns HTTP 500', () async {
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, customRepo],
      });

      final service = serviceWithRoutes({
        primaryRepo: repoJson([
          {'name': 'Kept', 'pkg': 'pkg.kept', 'code': 1, 'version': '1.0'},
        ]),
        customRepo: 500,
      });
      await service.initialize();

      final result = await service.fetchRepository();
      expect(result.extensions.single.pkg, 'pkg.kept');
      expect(result.errors, {customRepo: 'HTTP 500'});
    });

    test('names an unparseable repository instead of showing it as empty',
        () async {
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, customRepo],
      });

      final service = serviceWithRoutes({
        primaryRepo: repoJson([
          {'name': 'Kept', 'pkg': 'pkg.kept', 'code': 1, 'version': '1.0'},
        ]),
        customRepo: utf8.encode('this is not a repository index'),
      });
      await service.initialize();

      final result = await service.fetchRepository();
      expect(result.extensions, hasLength(1));
      expect(result.errors[customRepo], 'no extensions in the repository index');
    });

    test('an explicit repoUrl reads only that repository', () async {
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, customRepo],
      });

      final service = serviceWithRoutes({
        primaryRepo: repoJson([
          {'name': 'Kept', 'pkg': 'pkg.kept', 'code': 1, 'version': '1.0'},
        ]),
        customRepo: repoJson([
          {'name': 'Custom', 'pkg': 'pkg.custom', 'code': 1, 'version': '1.0'},
        ]),
      });
      await service.initialize();

      final result = await service.fetchRepository(repoUrl: customRepo);
      expect(result.extensions.single.pkg, 'pkg.custom');
    });

    test('normalizes GitHub raw links, falls back on 404 index.pb to index.min.json, and reads repo.json', () async {
      const githubRawRepo =
          'https://github.com/example-org/custom-repo/raw/repo/index.pb';
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, githubRawRepo],
      });

      final service = serviceWithRoutes({
        primaryRepo: repoJson([
          {'name': 'Primary Item', 'pkg': 'pkg.primary', 'code': 1, 'version': '1.0'},
        ]),
        'https://raw.githubusercontent.com/example-org/custom-repo/repo/index.pb': 404,
        'https://raw.githubusercontent.com/example-org/custom-repo/repo/index.min.json':
            repoJson([
          {
            'name': 'Custom Source',
            'pkg': 'pkg.custom.example',
            'apk': 'custom-v1.0.apk',
            'code': 5,
            'version': '1.0',
          },
        ]),
        'https://raw.githubusercontent.com/example-org/custom-repo/repo/repo.json':
            utf8.encode(jsonEncode({
          'meta': {
            'name': 'ThirdPartyRepo',
            'signingKeyFingerprint': 'cafebabe1234',
          },
        })),
      });
      await service.initialize();

      final result = await service.fetchRepository();
      expect(result.errors, isEmpty);
      final customExt = result.extensions.firstWhere(
        (e) => e.pkg == 'pkg.custom.example',
      );
      expect(customExt.repoLabel, 'ThirdPartyRepo');
      expect(
        customExt.apk,
        'https://raw.githubusercontent.com/example-org/custom-repo/repo/apk/custom-v1.0.apk',
      );
      expect(service.signaturesByPkg['pkg.custom.example'], 'cafebabe1234');
    });

    test('reports a clear 404 message when neither index.pb nor JSON fallbacks exist', () async {
      const deadRepo = 'https://dead.example/repo/index.pb';
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, deadRepo],
      });

      final service = serviceWithRoutes({
        primaryRepo: repoJson([
          {'name': 'Kept', 'pkg': 'pkg.kept', 'code': 1, 'version': '1.0'},
        ]),
        'https://dead.example/repo/index.pb': 404,
        'https://dead.example/repo/index.min.json': 404,
        'https://dead.example/repo/index.json': 404,
      });
      await service.initialize();

      final result = await service.fetchRepository();
      expect(result.extensions, hasLength(1));
      expect(
        result.errors[deadRepo],
        'HTTP 404 (no index.pb or index.min.json found)',
      );
    });
  });

  group('MihonExtension NSFW serialization', () {
    test('toJson preserves the 1/2/3 rating through a round trip', () {
      for (final rating in [1, 2, 3]) {
        final ext = MihonExtension(
          pkg: 'pkg.r$rating',
          name: 'R$rating',
          versionName: '1',
          versionCode: 1,
          nsfw: rating,
          isNsfw: rating == 3,
        );
        expect(ext.toJson()['nsfw'], rating);
        expect(MihonExtension.fromJson(ext.toJson()).nsfw, rating);
      }
    });

    test('an adult entry built from the boolean alone never serializes as safe',
        () {
      const ext = MihonExtension(
        pkg: 'pkg.adult',
        name: 'Adult',
        versionName: '1',
        versionCode: 1,
        isNsfw: true,
      );
      expect(ext.nsfwRating, 3);
      expect(ext.toJson()['nsfw'], 3);
      expect(MihonExtension.fromJson(ext.toJson()).isNsfw, isTrue);
    });

    test('an unknown rating serializes as safe', () {
      const ext = MihonExtension(
        pkg: 'pkg.unknown',
        name: 'Unknown',
        versionName: '1',
        versionCode: 1,
      );
      expect(ext.toJson()['nsfw'], 1);
    });
  });

  group('Global search inclusion', () {
    const ext = MihonExtension(
      pkg: 'pkg.multi',
      name: 'Multi',
      versionName: '1',
      versionCode: 1,
      sources: [
        MihonSourceInfo(id: '11', name: 'One'),
        MihonSourceInfo(id: '22', name: 'Two'),
      ],
    );

    test('the extension-level switch covers every source', () async {
      SharedPreferences.setMockInitialValues({});
      final service = MihonExtensionService();

      expect(service.isExtensionIncludedInGlobalSearch(ext), isTrue);

      await service.setExtensionIncludedInGlobalSearch(ext, false);
      expect(service.isIncludedInGlobalSearch('11'), isFalse);
      expect(service.isIncludedInGlobalSearch('22'), isFalse);
      expect(service.isExtensionIncludedInGlobalSearch(ext), isFalse);

      await service.setExtensionIncludedInGlobalSearch(ext, true);
      expect(service.isExtensionIncludedInGlobalSearch(ext), isTrue);
    });
  });

  group('native channel contract', () {
    late FakeMihonChannel fake;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      fake = FakeMihonChannel();
    });

    tearDown(() => fake.dispose());

    test('getDetails sends the source, url and title', () async {
      final service = MihonExtensionService();
      await service.getDetails('123', '/manga/x', title: 'X');

      fake.expectArgs('getDetails', {
        'sourceId': '123',
        'url': '/manga/x',
        'title': 'X',
      });
    });

    test('getChapters sends the source, url and title', () async {
      final service = MihonExtensionService();
      await service.getChapters('123', '/manga/x', title: 'X');

      fake.expectArgs('getChapters', {
        'sourceId': '123',
        'url': '/manga/x',
        'title': 'X',
      });
    });

    test('getPages sends only source and url and parses the page list', () async {
      fake.responses['getPages'] = [
        {'index': 0, 'url': 'https://cdn.test/1.jpg', 'imageUrl': 'https://cdn.test/1.jpg'},
      ];
      final service = MihonExtensionService();
      final pages = await service.getPages('123', '/chapter/9');

      fake.expectArgs('getPages', {'sourceId': '123', 'url': '/chapter/9'});
      expect(fake.callFor('getPages')!.arguments, isNot(contains('title')));
      expect(pages.single['imageUrl'], 'https://cdn.test/1.jpg');
    });
  });

  group('memo round-trip contract', () {
    late FakeMihonChannel fake;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      fake = FakeMihonChannel();
    });

    tearDown(() => fake.dispose());

    test('getDetails forwards an explicit memo and records the response memo',
        () async {
      fake.responses['getDetails'] = {
        'url': '/manga/x',
        'title': 'X',
        'memo': '{"token":"abc"}',
      };
      final service = MihonExtensionService();

      await service.getDetails('123', '/manga/x', memo: '{"explicit":true}');

      fake.expectArgs('getDetails', {
        'sourceId': '123',
        'url': '/manga/x',
        'memo': '{"explicit":true}',
      });
      // The response memo lands in the persistent cold layer under the
      // native key format (kind `manga`, series url).
      expect(
        service.memoStore
            .memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
        '{"token":"abc"}',
      );
    });

    test(
        'getChapters sends the series memo and records every chapter memo row',
        () async {
      fake.responses['getChapters'] = [
        {'url': '/manga/x/ch-1', 'name': 'Ch. 1', 'memo': '{"c":"1"}'},
        {'url': '/manga/x/ch-2', 'name': 'Ch. 2'},
      ];
      final service = MihonExtensionService();

      await service.getChapters('123', '/manga/x', memo: '{"manga":"memo"}');

      fake.expectArgs('getChapters', {
        'sourceId': '123',
        'url': '/manga/x',
        'memo': '{"manga":"memo"}',
      });
      // Chapter memos record under kind `chapter` keyed by the ROW url.
      expect(
        service.memoStore
            .memoFor(sourceId: '123', kind: 'chapter', url: '/manga/x/ch-1'),
        '{"c":"1"}',
      );
      expect(
        service.memoStore
            .memoFor(sourceId: '123', kind: 'chapter', url: '/manga/x/ch-2'),
        isNull,
        reason: 'a row without a memo records nothing',
      );
    });

    test('getPages forwards the chapter memo', () async {
      final service = MihonExtensionService();

      await service.getPages('123', '/manga/x/ch-9', memo: '{"c":"9"}');

      fake.expectArgs('getPages', {
        'sourceId': '123',
        'url': '/manga/x/ch-9',
        'memo': '{"c":"9"}',
      });
    });

    test('a null memo still rides the args map (native reads null)', () async {
      final service = MihonExtensionService();
      await service.getDetails('123', '/manga/x');

      fake.expectArgs('getDetails', {'memo': null});
    });

    test('a stored chapter memo supplies getPages when the caller passes none',
        () async {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'chapter', url: '/manga/x/ch-9', memo: '{"stored":"1"}');
      final service = MihonExtensionService(memoStore: store);

      await service.getPages('123', '/manga/x/ch-9');

      expect(
        fake.callFor('getPages')!.arguments['memo'],
        '{"stored":"1"}',
        reason: 'the store is the fallback when no explicit memo is given',
      );
    });

    test('a stored manga memo supplies details and chapters fallbacks',
        () async {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"stored":"m"}');
      final service = MihonExtensionService(memoStore: store);

      await service.getDetails('123', '/manga/x');
      await service.getChapters('123', '/manga/x');

      expect(fake.callFor('getDetails')!.arguments['memo'], '{"stored":"m"}');
      expect(fake.callFor('getChapters')!.arguments['memo'], '{"stored":"m"}');
    });

    test('an explicit memo always wins over the stored fallback', () async {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"stored":"m"}');
      final service = MihonExtensionService(memoStore: store);

      await service.getDetails('123', '/manga/x', memo: '{"explicit":"m"}');

      expect(fake.callFor('getDetails')!.arguments['memo'], '{"explicit":"m"}');
    });

    test('a blank response memo never overwrites or records anything',
        () async {
      fake.responses['getDetails'] = {'url': '/manga/x', 'memo': null};
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"keep":"1"}');
      final service = MihonExtensionService(memoStore: store);

      await service.getDetails('123', '/manga/x');

      expect(
        service.memoStore
            .memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
        '{"keep":"1"}',
        reason: 'a null/blank response memo must not clobber the store',
      );
    });
  });

  group('channel timeout backstop', () {
    late FakeMihonChannel fake;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      fake = FakeMihonChannel();
    });

    tearDown(() => fake.dispose());

    test('the Dart backstop map covers all 31 channel methods', () {
      expect(
        MihonExtensionService.channelTimeouts,
        const {
          'listExtensions': Duration(seconds: 20),
          'extractExtensionIconToFile': Duration(seconds: 15),
          'installExtension': Duration(seconds: 60),
          'uninstallExtension': Duration(seconds: 20),
          'getPopular': Duration(seconds: 25),
          'getLatest': Duration(seconds: 25),
          'search': Duration(seconds: 25),
          'getDetails': Duration(seconds: 30),
          'getChapters': Duration(seconds: 30),
          'getPages': Duration(seconds: 30),
          'resolvePageUrl': Duration(seconds: 25),
          'resolvePageUrls': Duration(seconds: 30),
          'evictPageUrl': Duration(seconds: 10),
          'fetchImageToFile': Duration(seconds: 40),
          'cancelImageFetches': Duration(seconds: 10),
          'getFilters': Duration(seconds: 30),
          'getImageHeaders': Duration(seconds: 30),
          'clearCache': Duration(seconds: 20),
          'flushCookies': Duration(seconds: 20),
          'clearCookies': Duration(seconds: 20),
          'getHttpCacheSize': Duration(seconds: 15),
          'getNativeImageCacheBytes': Duration(seconds: 15),
          'clearNativeImagePool': Duration(seconds: 20),
          'getDohProvider': Duration(seconds: 15),
          'setDohProvider': Duration(seconds: 15),
          'getSourcePreferences': Duration(seconds: 20),
          'setSourcePreference': Duration(seconds: 20),
          'clickSourcePreference': Duration(seconds: 20),
          'solveCloudflare': Duration(seconds: 35),
          'finalizeWebViewSolve': Duration(seconds: 15),
          'getCookieHeader': Duration(seconds: 20),
        },
      );
    });

    test('every invokeMethod call site is covered by a timeout entry', () {
      final source =
          File('lib/services/mihon/mihon_extension_service.dart').readAsStringSync();
      final callSites = RegExp(
        r"invokeMethod(?:<[^;]*?>)?\(\s*'([A-Za-z]+)'",
      )
          .allMatches(source)
          .map((m) => m.group(1)!)
          .toSet();

      expect(callSites, hasLength(31),
          reason: 'the contract regex must keep finding every call site');
      expect(
        callSites.difference(MihonExtensionService.channelTimeouts.keys.toSet()),
        isEmpty,
        reason: 'a channel call without a Dart backstop can hang a widget forever',
      );
      expect(
        MihonExtensionService.channelTimeouts.keys.toSet().difference(callSites),
        isEmpty,
        reason: 'a timeout entry without a call site is dead configuration',
      );
    });

    test('a wedged channel surfaces the typed empty result inside the timeout',
        () async {
      fake.wedgedMethods.addAll(['getDetails', 'getChapters', 'getPages', 'search']);
      final service = MihonExtensionService(
        channelTimeouts: const {
          'getDetails': Duration(milliseconds: 50),
          'getChapters': Duration(milliseconds: 50),
          'getPages': Duration(milliseconds: 50),
          'search': Duration(milliseconds: 50),
        },
      );

      final watch = Stopwatch()..start();
      expect(await service.getDetails('123', '/manga/x'), isEmpty);
      expect(await service.getChapters('123', '/manga/x'), isEmpty);
      expect(await service.getPages('123', '/chapter/9'), isEmpty);
      final searchResult = await service.search('123', 'query');
      expect(searchResult['entries'], isEmpty);
      expect(searchResult['hasMore'], isFalse);
      expect(searchResult['error'], isA<String>().having((s) => s, 'error', isNotEmpty));
      watch.stop();
      expect(watch.elapsed.inSeconds, lessThan(5),
          reason: 'the backstop must break out long before a real 20s+ guard');
    });

    test('a wedged browse call rethrows the timeout to the adapter', () async {
      fake.wedgedMethods.add('getPopular');
      final service = MihonExtensionService(
        channelTimeouts: const {'getPopular': Duration(milliseconds: 50)},
      );

      await expectLater(
        service.getPopular('123'),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('a wedged filters call rethrows the timeout to the sheet', () async {
      fake.wedgedMethods.add('getFilters');
      final service = MihonExtensionService(
        channelTimeouts: const {'getFilters': Duration(milliseconds: 50)},
      );

      await expectLater(
        service.getFilters('123'),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('a wedged uninstall reports a readable timeout reason', () async {
      fake.wedgedMethods.add('uninstallExtension');
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);

      final service = MihonExtensionService(
        channelTimeouts: const {'uninstallExtension': Duration(milliseconds: 50)},
      );

      final ok = await service.uninstall('pkg.a');
      expect(ok, isFalse);
      expect(service.lastUninstallError, contains('timed out'));
    });
  });

  group('typed channel failures', () {
    late FakeMihonChannel fake;
    setUp(() => fake = FakeMihonChannel());
    tearDown(() => fake.dispose());

    test('a native source error on getChapters throws the typed reason',
        () async {
      fake.errorReplies['getChapters'] = [
        'SOURCE_ERROR',
        'IOException: Source blocked by Cloudflare',
      ];
      final service = MihonExtensionService();

      await expectLater(
        service.getChapters('123', '/manga/x'),
        throwsA(isA<MihonSourceCallException>().having(
          (e) => e.message,
          'message',
          'IOException: Source blocked by Cloudflare',
        )),
      );
    });

    test('a native timeout on getPages throws the typed reason', () async {
      fake.errorReplies['getPages'] = ['TIMEOUT', 'pages timed out after 20s'];
      final service = MihonExtensionService();

      await expectLater(
        service.getPages('123', '/chapter/9'),
        throwsA(isA<MihonSourceCallException>().having(
          (e) => e.message,
          'message',
          'pages timed out after 20s',
        )),
      );
    });

    test('a wedged channel still degrades to an empty list, not a throw',
        () async {
      // The Dart backstop firing means the platform channel itself is
      // wedged - that stays a diagnostic-crash path, not a UI-facing
      // source failure.
      fake.wedgedMethods.add('getChapters');
      final service = MihonExtensionService(
        channelTimeouts: const {'getChapters': Duration(milliseconds: 50)},
      );

      expect(await service.getChapters('123', '/manga/x'), isEmpty);
    });
  });

  group('installFromUrl durability', () {
    // Pinned to the service's documented floor by the sync test below; the
    // payload sizes here are built relative to it.
    const int apkFloor = 10 * 1024;
    final List<int> bigApk = List.filled(apkFloor + 8192, 0x61);

    // The hardcoded repo/apk/ fallback is retired: a relative apk name only
    // downloads when the caller names its base explicitly.
    const explicitBase = 'https://repo.test/apk/';

    const providerChannel = MethodChannel('plugins.flutter.io/path_provider');
    late Directory tempRoot;
    late FakeMihonChannel fake;

    /// Registers the [path_provider] mock and builds a service whose Dio
    /// downloads are served by [adapter].
    MihonExtensionService makeService(HttpClientAdapter adapter) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(providerChannel, (call) async {
        if (call.method == 'getTemporaryDirectory') return tempRoot.path;
        return null;
      });
      final dio = Dio()..httpClientAdapter = adapter;
      return MihonExtensionService(dio: dio);
    }

    List<String> leftoverTempFiles() => tempRoot
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .where((name) => name.startsWith('temp_'))
        .toList();

    List<String> installedPaths() => fake
        .callsFor('installExtension')
        .map((c) => (c.arguments as Map)['path'] as String)
        .toList();

    setUp(() async {
      MihonExtensionService.debugMockAndroid = true;
      tempRoot = await Directory.systemTemp.createTemp('mihon_install_test');
      fake = FakeMihonChannel();
    });

    tearDown(() async {
      fake.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(providerChannel, null);
      MihonExtensionService.debugMockAndroid = false;
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('a successful download installs and deletes its temp file', () async {
      fake.responses['installExtension'] = true;
      final service = makeService(_FakeByteAdapter(bigApk));

      final ok = await service.installFromUrl('ext.apk', 'pkg.success', baseUrl: explicitBase);

      expect(ok, isTrue);
      expect(installedPaths(), hasLength(1));
      expect(installedPaths().single, contains('pkg.success'));
      expect(leftoverTempFiles(), isEmpty,
          reason: 'the finally must delete the temp apk on success too');
    });

    test('an undersized payload is rejected before the native installer',
        () async {
      // The fake installer would "succeed", so any call at all is a failure.
      fake.responses['installExtension'] = true;
      final service = makeService(_FakeByteAdapter(List.filled(500, 0x61)));

      final ok = await service.installFromUrl('ext.apk', 'pkg.small', baseUrl: explicitBase);

      expect(ok, isFalse);
      expect(fake.callsFor('installExtension'), isEmpty,
          reason: 'an error page or empty stub must never reach the installer');
      expect(leftoverTempFiles(), isEmpty,
          reason: 'the finally must delete the rejected download');
    });

    test('a declared content length below the floor aborts the download',
        () async {
      fake.responses['installExtension'] = true;
      // The body itself is big enough to pass the on-disk check, so only the
      // declared-length layer can reject this download.
      final service = makeService(_DeclaredLengthAdapter(
        bigApk,
        declaredLength: 100,
      ));

      final ok = await service.installFromUrl('ext.apk', 'pkg.shortlength', baseUrl: explicitBase);

      expect(ok, isFalse);
      expect(fake.callsFor('installExtension'), isEmpty);
      expect(leftoverTempFiles(), isEmpty);
    });

    test('a mid-copy network failure leaves no temp file behind', () async {
      fake.responses['installExtension'] = true;
      final service = makeService(_MidCopyFailAdapter(bigApk));

      final ok = await service.installFromUrl('ext.apk', 'pkg.midcopy', baseUrl: explicitBase);

      expect(ok, isFalse);
      expect(fake.callsFor('installExtension'), isEmpty);
      expect(leftoverTempFiles(), isEmpty);
    });

    test('a native install error still deletes the temp file', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('koma/mihon_extension'),
        (call) async {
          if (call.method == 'installExtension') {
            throw PlatformException(code: 'install_failed', message: 'no space left');
          }
          return null;
        },
      );
      final service = makeService(_FakeByteAdapter(bigApk));

      final ok = await service.installFromUrl('ext.apk', 'pkg.leak', baseUrl: explicitBase);

      expect(ok, isFalse);
      expect(leftoverTempFiles(), isEmpty,
          reason:
              'the finally must delete the temp apk even when the native install throws');
    });

    test('two rapid installs of the same package use distinct temp names',
        () async {
      fake.responses['installExtension'] = true;
      final service = makeService(_FakeByteAdapter(bigApk));

      await service.installFromUrl('ext.apk', 'pkg.rapid', baseUrl: explicitBase);
      await service.installFromUrl('ext.apk', 'pkg.rapid', baseUrl: explicitBase);

      final paths = installedPaths();
      expect(paths, hasLength(2));
      expect(paths.first, isNot(paths.last),
          reason: 'a fixed temp name collides on concurrent installs');
    });

    test('tempApkFileName is unique per call and stable in shape', () {
      final a = MihonExtensionService.tempApkFileName('pkg.a', micros: 1000, random: 1);
      final b = MihonExtensionService.tempApkFileName('pkg.a', micros: 1000, random: 2);
      final c = MihonExtensionService.tempApkFileName('pkg.a', micros: 2000, random: 1);

      expect(a, 'temp_pkg.a_1000_0001.apk');
      expect(b, isNot(a), reason: 'same microsecond, different random suffix');
      expect(c, isNot(a), reason: 'different timestamp');
      expect(
        MihonExtensionService.tempApkFileName('pkg.a'),
        isNot(MihonExtensionService.tempApkFileName('pkg.a')),
        reason: 'two real rapid calls must not collide',
      );
    });

    test('the documented download floor stays at the required 10 KB', () {
      expect(MihonExtensionService.minApkDownloadBytes, apkFloor);
    });

    test('a relative apk name without an explicit base url fails loudly',
        () async {
      final captured = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        captured.add(message ?? '');
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      final adapter = _RecordingAdapter(bigApk);
      final service = makeService(adapter);

      final ok = await service.installFromUrl('ext.apk', 'pkg.nourl');

      expect(ok, isFalse);
      expect(adapter.requested, isEmpty,
          reason: 'the retired repo/apk/ fallback must not fetch anything');
      expect(fake.callsFor('installExtension'), isEmpty,
          reason: 'nothing reaches the installer without a downloadable URL');
      expect(leftoverTempFiles(), isEmpty);
      expect(captured.join('\n'), contains('no downloadable APK URL'),
          reason: 'the log must name the cause');
    });

    test('an explicit base url still joins a relative apk name', () async {
      fake.responses['installExtension'] = true;
      final adapter = _RecordingAdapter(bigApk);
      final service = makeService(adapter);

      final ok = await service.installFromUrl(
        'ext.apk',
        'pkg.join',
        baseUrl: 'https://repo.example/apk/',
      );

      expect(ok, isTrue);
      expect(adapter.requested, ['https://repo.example/apk/ext.apk']);
    });

    test('an absolute apk url is used as-is, ignoring any base url', () async {
      fake.responses['installExtension'] = true;
      final adapter = _RecordingAdapter(bigApk);
      final service = makeService(adapter);

      final ok = await service.installFromUrl(
        'https://cdn.example/ext.apk',
        'pkg.absolute',
        baseUrl: 'https://repo.example/apk/',
      );

      expect(ok, isTrue);
      expect(adapter.requested, ['https://cdn.example/ext.apk']);
    });
  });

  group('repository trust chain', () {
    const String wireskipPkg = 'eu.kanade.tachiyomi.extension.en.wireskip';
    const String primaryRepo = 'https://primary.example/index.pb';
    const String customRepo = 'https://custom.example/index.pb';
    final List<int> fixturePb =
        File('test/fixtures/mihon_index_sample.pb').readAsBytesSync();
    final List<int> bigApk =
        List.filled(MihonExtensionService.minApkDownloadBytes + 1024, 0x61);

    const providerChannel = MethodChannel('plugins.flutter.io/path_provider');
    late Directory tempRoot;
    late FakeMihonChannel fake;

    MihonExtensionService makeService(Dio dio) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(providerChannel, (call) async {
        if (call.method == 'getTemporaryDirectory') return tempRoot.path;
        return null;
      });
      return MihonExtensionService(dio: dio);
    }

    Map<String, Object?> installArgs() => Map<String, Object?>.from(
        fake.callFor('installExtension')!.arguments as Map);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      MihonExtensionService.debugMockAndroid = true;
      fake = FakeMihonChannel();
      tempRoot = await Directory.systemTemp.createTemp('mihon_trust_test');
    });

    tearDown(() {
      fake.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(providerChannel, null);
      MihonExtensionService.debugMockAndroid = false;
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('fetchRepository surfaces the repo fingerprint for every extension',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _RoutingByteAdapter({
          primaryRepo: fixturePb,
        });
      final service = MihonExtensionService(dio: dio);
      await service.addRepository(primaryRepo);

      final result = await service.fetchRepository();

      expect(result.errors, isEmpty);
      expect(result.extensions, isNotEmpty);
      for (final ext in result.extensions) {
        expect(service.signaturesByPkg[ext.pkg], startsWith('9add655a'),
            reason: '${ext.pkg} must carry the repo signing fingerprint');
      }
    });

    test('the winning repository governs a package fingerprint', () async {
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [primaryRepo, customRepo],
      });
      final dio = Dio()
        ..httpClientAdapter = _RoutingByteAdapter({
          // The primary repo carries the fingerprint and also lists wireskip.
          primaryRepo: fixturePb,
          customRepo: utf8.encode(jsonEncode([
            {
              'name': 'Custom Wire Skip',
              'pkg': wireskipPkg,
              'code': 99,
              'version': '9.9',
            },
            {
              'name': 'Custom Only',
              'pkg': 'pkg.customonly',
              'code': 1,
              'version': '1.0',
            },
          ])),
        });
      final service = MihonExtensionService(dio: dio);
      await service.initialize();

      final result = await service.fetchRepository();

      expect(result.errors, isEmpty);
      // The first repo wins the shared package, so its fingerprint governs.
      expect(
        result.extensions
            .firstWhere((e) => e.pkg == wireskipPkg)
            .name,
        'Wire Skip Scans',
      );
      expect(service.signaturesByPkg[wireskipPkg], startsWith('9add655a'));
      // A package won by a fingerprint-less repository vouches nothing: it
      // must never inherit another repo's fingerprint.
      expect(service.signaturesByPkg.containsKey('pkg.customonly'), isFalse);
    });

    test('a repository install pins the package and the repo fingerprint',
        () async {
      fake.responses['installExtension'] = true;
      final dio = Dio()
        ..httpClientAdapter = _RoutingByteAdapter({
          primaryRepo: fixturePb,
          'https://repo.example/apk/ws.apk': bigApk,
        });
      final service = makeService(dio);
      await service.addRepository(primaryRepo);
      await service.fetchRepository();

      final ok = await service.installFromUrl(
        'ws.apk',
        wireskipPkg,
        baseUrl: 'https://repo.example/apk/',
      );

      expect(ok, isTrue);
      final args = installArgs();
      expect(args['expectedPkg'], wireskipPkg);
      expect(args['expectedSignature'], startsWith('9add655a'));
    });

    test('a repo install without a known fingerprint still pins the package',
        () async {
      fake.responses['installExtension'] = true;
      final service = makeService(
        Dio()..httpClientAdapter = _RecordingAdapter(bigApk),
      );

      final ok = await service.installFromUrl(
        'https://cdn.example/ext.apk',
        'pkg.unknownfp',
      );

      expect(ok, isTrue);
      final args = installArgs();
      expect(args['expectedPkg'], 'pkg.unknownfp');
      expect(args.containsKey('expectedSignature'), isFalse,
          reason: 'no repo fingerprint exists, so none is claimed');
    });

    test('a local file-picker install sends no trust args', () async {
      fake.responses['installExtension'] = true;
      final service = MihonExtensionService();

      await service.installFromFile('/tmp/local.apk');

      final args = installArgs();
      expect(args['path'], '/tmp/local.apk');
      expect(args.containsKey('expectedPkg'), isFalse,
          reason: 'no repo fingerprint exists for a local install');
      expect(args.containsKey('expectedSignature'), isFalse);
    });

    test('installFromFile forwards explicit trust args to the channel',
        () async {
      fake.responses['installExtension'] = true;
      final service = MihonExtensionService();

      await service.installFromFile(
        '/tmp/local.apk',
        expectedPkg: 'pkg.a',
        expectedSignature: 'deadbeef',
      );

      fake.expectArgs('installExtension', {
        'path': '/tmp/local.apk',
        'expectedPkg': 'pkg.a',
        'expectedSignature': 'deadbeef',
      });
    });

    test('a native refusal surfaces false and logs the native reason',
        () async {
      final captured = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        captured.add(message ?? '');
      };
      addTearDown(() => debugPrint = originalDebugPrint);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('koma/mihon_extension'),
        (call) async {
          if (call.method == 'installExtension') {
            throw PlatformException(
              code: 'install_failed',
              message: 'APK signature mismatch for pkg.a',
            );
          }
          return null;
        },
      );
      final service = MihonExtensionService();

      final ok = await service.installFromFile(
        '/tmp/local.apk',
        expectedPkg: 'pkg.a',
        expectedSignature: '9add655a',
      );

      expect(ok, isFalse);
      expect(captured.join('\n'), contains('APK signature mismatch for pkg.a'),
          reason: 'the native message names the exact reason');
    });

    test('the pkg -> fingerprint map survives a restart without a refetch',
        () async {
      // The device has wireskip installed (with native sources, so the boot
      // backfill never runs and the test stays deterministic).
      fake.responses['listExtensions'] = [
        {
          'pkg': wireskipPkg,
          'name': 'Wire Skip Scans',
          'versionName': '1.0',
          'versionCode': 1,
          'sources': [
            {
              'id': '42',
              'name': 'Wire Skip',
              'lang': 'en',
              'baseUrl': 'https://wireskip.test',
            }
          ],
        }
      ];
      // First boot: the repo answers.
      final firstDio = Dio()
        ..httpClientAdapter = _RoutingByteAdapter({
          primaryRepo: fixturePb,
        });
      final first = MihonExtensionService(dio: firstDio);
      await first.initialize();
      await first.addRepository(primaryRepo);
      await first.fetchRepository();
      expect(first.signaturesByPkg[wireskipPkg], startsWith('9add655a'));
      // Let the fire-and-forget persist land.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Second boot: the repository route is DEAD (any refetch fails), only
      // the APK download answers - so a signature can only come from the
      // persisted cache.
      final secondDio = Dio()
        ..httpClientAdapter = _RoutingByteAdapter({
          'https://repo.example/apk/ws.apk': bigApk,
        });
      final second = makeService(secondDio);
      await second.initialize();

      expect(second.signaturesByPkg[wireskipPkg],
          first.signaturesByPkg[wireskipPkg],
          reason: 'the fingerprint must persist with the Discover cache');

      fake.responses['installExtension'] = true;
      final ok = await second.installFromUrl(
        'https://repo.example/apk/ws.apk',
        wireskipPkg,
      );

      expect(ok, isTrue);
      final args = installArgs();
      expect(args['expectedPkg'], wireskipPkg);
      expect(args['expectedSignature'], first.signaturesByPkg[wireskipPkg],
          reason: 'an install right after a cold start is still verified');
    });
  });

  group('listExtensions lazy icon loading', () {
    late FakeMihonChannel fake;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      fake = FakeMihonChannel();
    });

    tearDown(() => fake.dispose());

    test('initialize requests includeIcons: false and preserves cached iconBytes',
        () async {
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);
      final pngBytes = Uint8List.fromList([137, 80, 78, 71]);
      fake.responses['listExtensions'] = [
        {
          'pkg': 'pkg.fast',
          'name': 'Fast Ext',
          'versionName': '1.0',
          'versionCode': 1,
          'sources': [],
        }
      ];

      final service = MihonExtensionService();
      await service.initialize();

      fake.expectArgs('listExtensions', {'includeIcons': false});
      expect(service.installed.single.iconBytes, isNull);

      // Opening ExtensionsScreen fetches icons on demand.
      fake.responses['listExtensions'] = [
        {
          'pkg': 'pkg.fast',
          'name': 'Fast Ext',
          'versionName': '1.0',
          'versionCode': 1,
          'icon': pngBytes,
          'sources': [],
        }
      ];
      await service.loadInstalled(includeIcons: true);
      expect(service.installed.single.iconBytes, equals(pngBytes));

      // A subsequent lightweight icon-less refresh retains decoded iconBytes.
      fake.responses['listExtensions'] = [
        {
          'pkg': 'pkg.fast',
          'name': 'Fast Ext',
          'versionName': '1.0',
          'versionCode': 1,
          'sources': [],
        }
      ];
      await service.loadInstalled(includeIcons: false);
      expect(service.installed.single.iconBytes, equals(pngBytes));
    });
  });

  group('provider attribution persistence and update notifications', () {
    late FakeMihonChannel fake;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      fake = FakeMihonChannel();
    });

    tearDown(() => fake.dispose());

    test('persists repoNamesByPkg across restarts and preserves hasUpdate/apk on loadInstalled',
        () async {
      MihonExtensionService.debugMockAndroid = true;
      addTearDown(() => MihonExtensionService.debugMockAndroid = false);

      const repoUrl =
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json';
      const repoJsonUrl =
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/repo.json';
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [repoUrl],
      });

      fake.responses['listExtensions'] = [
        {
          'pkg': 'pkg.exta',
          'name': 'Ext A',
          'versionName': '1.0',
          'versionCode': 1,
          'sources': [],
        },
        {
          'pkg': 'pkg.extb',
          'name': 'Ext B',
          'versionName': '1.0',
          'versionCode': 1,
          'sources': [],
        },
      ];

      final dio = Dio()
        ..httpClientAdapter = _RoutingByteAdapter({
          repoUrl: utf8.encode(jsonEncode([
            {
              'name': 'Ext A',
              'pkg': 'pkg.exta',
              'code': 2,
              'version': '2.0',
              'apk': 'exta-v2.apk',
            },
            {
              'name': 'Ext B',
              'pkg': 'pkg.extb',
              'code': 2,
              'version': '2.0',
              'apk': 'extb-v2.apk',
            },
          ])),
          repoJsonUrl: utf8.encode(jsonEncode({
            'meta': {'name': 'Keiyoushi Extensions', 'shortName': 'Keiyoushi'},
          })),
        });

      final notifier = _FakeUpdateNotificationService();
      final service = MihonExtensionService(
        dio: dio,
        notificationService: notifier,
      );
      await service.initialize();
      await service.checkForUpdatesIfDue(force: true);

      expect(service.pendingUpdateCount, 2);
      expect(notifier.shownBatches, hasLength(1));
      expect(
        service.repoLabelForExtension(service.installed.first),
        'Keiyoushi',
      );

      // Re-running with identical update signature must not re-notify.
      await service.checkForUpdatesIfDue(force: true);
      expect(notifier.shownBatches, hasLength(1));

      // Upgrading one extension (versionCode changes) preserves hasUpdate/apk on the other.
      fake.responses['listExtensions'] = [
        {
          'pkg': 'pkg.exta',
          'name': 'Ext A',
          'versionName': '2.0',
          'versionCode': 2,
          'sources': [],
        },
        {
          'pkg': 'pkg.extb',
          'name': 'Ext B',
          'versionName': '1.0',
          'versionCode': 1,
          'sources': [],
        },
      ];
      await service.loadInstalled();
      final extB = service.installed.firstWhere((e) => e.pkg == 'pkg.extb');
      expect(extB.hasUpdate, isTrue);
      expect(extB.apk, isNotNull);

      // Fresh service instance restores persisted provider name from SharedPreferences.
      final restarted = MihonExtensionService(
        dio: dio,
        notificationService: notifier,
      );
      await restarted.initialize();
      expect(
        restarted.repoLabelForExtension(restarted.installed.first),
        'Keiyoushi',
      );

      // Once zero updates remain, checkForUpdatesIfDue cancels the OS notification.
      fake.responses['listExtensions'] = [
        {
          'pkg': 'pkg.exta',
          'name': 'Ext A',
          'versionName': '2.0',
          'versionCode': 2,
          'sources': [],
        },
        {
          'pkg': 'pkg.extb',
          'name': 'Ext B',
          'versionName': '2.0',
          'versionCode': 2,
          'sources': [],
        },
      ];
      await service.loadInstalled();
      await service.checkForUpdatesIfDue(force: true);
      expect(service.pendingUpdateCount, 0);
      expect(notifier.cancelCalls, greaterThanOrEqualTo(1));
    });
  });
}

class _FakeUpdateNotificationService extends UpdateNotificationService {
  final List<List<String>> shownBatches = [];
  int cancelCalls = 0;

  @override
  Future<bool> showExtensionUpdates(List<String> extensionNames) async {
    shownBatches.add(List<String>.of(extensionNames));
    return true;
  }

  @override
  Future<void> cancelExtensionUpdates() async {
    cancelCalls++;
  }
}
