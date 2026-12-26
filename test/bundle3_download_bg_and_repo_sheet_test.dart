import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/screens/extensions/extensions_screen.dart';
import 'package:koma/screens/profile/update_settings_screen.dart';
import 'package:koma/services/background_update_scheduler.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_cleanup_prefs.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubDownloadSource extends ChapterSource {
  _StubDownloadSource({required this.id, required this.pageUrls});

  @override
  final String id;

  final List<String> pageUrls;

  @override
  String get name => 'Stub Source';

  @override
  String get keyPrefix => 'stub_';

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => pageUrls;
}

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.responses);

  final Map<String, ({int status, String body})> responses;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = options.uri.toString();
    final match = responses[key];
    if (match == null) {
      return ResponseBody.fromString('not found', 404);
    }
    return ResponseBody.fromString(
      match.body,
      match.status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Bundle 3 §4.3 — Per-host download concurrency window', () {
    test('DownloadCleanupPrefs persists and clamps maxConcurrentPagesPerHost',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = DownloadCleanupPrefs();
      await prefs.load();
      expect(prefs.maxConcurrentPagesPerHost, 1);

      await prefs.setMaxConcurrentPagesPerHost(3);
      expect(prefs.maxConcurrentPagesPerHost, 3);

      await prefs.setMaxConcurrentPagesPerHost(99);
      expect(prefs.maxConcurrentPagesPerHost, 3);

      await prefs.setMaxConcurrentPagesPerHost(0);
      expect(prefs.maxConcurrentPagesPerHost, 1);

      await prefs.setMaxConcurrentPagesPerHost(2);
      final reloaded = DownloadCleanupPrefs();
      await reloaded.load();
      expect(reloaded.maxConcurrentPagesPerHost, 2);
    });

    test('window=1 serializes pages and applies politeness gap', () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('koma_dl_serial_');
      addTearDown(() async {
        if (root.existsSync()) await root.delete(recursive: true);
      });

      var now = DateTime(2026, 12, 7, 12, 0, 0);
      var inFlight = 0;
      var maxInFlight = 0;
      final recordedDelays = <Duration>[];

      final source = _StubDownloadSource(
        id: 'stub_serial',
        pageUrls: [
          for (var i = 0; i < 4; i++) 'https://cdn.example.com/p$i.jpg',
        ],
      );

      final service = DownloadService(
        store: DownloadStore(),
        root: root,
        sources: [source],
        availableSpaceProvider: (_) async => -1,
        maxConcurrentPagesPerHostProvider: () => 1,
        now: () => now,
        delay: (d) async {
          recordedDelays.add(d);
          now = now.add(d);
        },
        cancellableFetcher: (url, headers, token) async {
          inFlight++;
          if (inFlight > maxInFlight) maxInFlight = inFlight;
          await Future<void>.delayed(Duration.zero);
          inFlight--;
          return Uint8List.fromList([1, 2, 3, 4]);
        },
      );
      addTearDown(service.dispose);
      await service.initialize();

      final entry = SourceEntry(
        sourceId: source.id,
        key: 'manga_serial',
        title: 'Serial Manga',
        coverUrl: '',
      );
      const chapter = Chapter(id: 'ch1', number: 1);

      await service.enqueue('stub_serial:manga_serial', source, entry, [chapter]);
      await service.onIdle;

      expect(maxInFlight, 1);
      expect(recordedDelays.length, greaterThanOrEqualTo(3));
      expect(
        service.statusFor('stub_serial:manga_serial', 'ch1'),
        DownloadTaskStatus.downloaded,
      );
    });

    test('window=3 runs up to 3 pages in flight per host and paces overflow',
        () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('koma_dl_win3_');
      addTearDown(() async {
        if (root.existsSync()) await root.delete(recursive: true);
      });

      var now = DateTime(2026, 12, 7, 12, 0, 0);
      var inFlight = 0;
      var maxInFlight = 0;
      final recordedDelays = <Duration>[];
      final firstWaveGates = <Completer<void>>[];

      final source = _StubDownloadSource(
        id: 'stub_win3',
        pageUrls: [
          for (var i = 0; i < 6; i++) 'https://cdn.example.com/p$i.jpg',
        ],
      );

      final service = DownloadService(
        store: DownloadStore(),
        root: root,
        sources: [source],
        availableSpaceProvider: (_) async => -1,
        maxConcurrentPagesPerHostProvider: () => 3,
        now: () => now,
        delay: (d) async {
          recordedDelays.add(d);
          now = now.add(d);
        },
        cancellableFetcher: (url, headers, token) async {
          inFlight++;
          if (inFlight > maxInFlight) maxInFlight = inFlight;
          if (firstWaveGates.length < 3) {
            final gate = Completer<void>();
            firstWaveGates.add(gate);
            if (firstWaveGates.length == 3) {
              for (final g in firstWaveGates) {
                if (!g.isCompleted) g.complete();
              }
            }
            await gate.future;
          } else {
            await Future<void>.delayed(Duration.zero);
          }
          inFlight--;
          return Uint8List.fromList([7, 8, 9]);
        },
      );
      addTearDown(service.dispose);
      await service.initialize();

      final entry = SourceEntry(
        sourceId: source.id,
        key: 'manga_win3',
        title: 'Parallel Manga',
        coverUrl: '',
      );
      const chapter = Chapter(id: 'ch1', number: 1);

      await service.enqueue('stub_win3:manga_win3', source, entry, [chapter]);
      await service.onIdle;

      expect(maxInFlight, 3);
      // Pages 0..2 launched with 0 delay; pages 3..5 hit saturated 3-slot window.
      expect(recordedDelays, isNotEmpty);
      expect(
        service.statusFor('stub_win3:manga_win3', 'ch1'),
        DownloadTaskStatus.downloaded,
      );
    });

    test('window=3 aborts siblings and cleans partial directory on error',
        () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('koma_dl_err3_');
      addTearDown(() async {
        if (root.existsSync()) await root.delete(recursive: true);
      });

      final source = _StubDownloadSource(
        id: 'stub_err3',
        pageUrls: [
          for (var i = 0; i < 5; i++) 'https://cdn.example.com/p$i.jpg',
        ],
      );

      final service = DownloadService(
        store: DownloadStore(),
        root: root,
        sources: [source],
        availableSpaceProvider: (_) async => -1,
        maxConcurrentPagesPerHostProvider: () => 3,
        delay: (_) async {},
        cancellableFetcher: (url, headers, token) async {
          if (url.endsWith('p1.jpg')) {
            throw Exception('network boom');
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return Uint8List.fromList([1, 2, 3]);
        },
      );
      addTearDown(service.dispose);
      await service.initialize();

      final entry = SourceEntry(
        sourceId: source.id,
        key: 'manga_err3',
        title: 'Failing Manga',
        coverUrl: '',
      );
      const chapter = Chapter(id: 'ch_err', number: 1);

      await service.enqueue('stub_err3:manga_err3', source, entry, [chapter]);
      await service.onIdle;

      expect(
        service.statusFor('stub_err3:manga_err3', 'ch_err'),
        DownloadTaskStatus.failed,
      );
      final chapterDir = Directory(
        '${root.path}/${DownloadStore.sanitize('stub_err3:manga_err3')}/${DownloadStore.sanitize('ch_err')}',
      );
      expect(chapterDir.existsSync(), isFalse);
    });
  });

  group('Bundle 3 §4.4 — Android background library update scheduler', () {
    test('UpdateSettingsStore syncs schedule/cancel & constraints to channel',
        () async {
      SharedPreferences.setMockInitialValues({});
      const testChannel = MethodChannel('koma/test_bg_updates');
      final calls = <MethodCall>[];
      int? pendingTriggerMs;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        calls.add(call);
        if (call.method == 'schedule') return true;
        if (call.method == 'cancel') return true;
        if (call.method == 'consumePendingTrigger') {
          final ts = pendingTriggerMs;
          pendingTriggerMs = null;
          return ts;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final scheduler = BackgroundUpdateScheduler(channel: testChannel)
        ..debugForceAndroid = true;

      final store = UpdateSettingsStore(backgroundScheduler: scheduler);
      await store.load();
      // Fresh install defaults to `never` -> cancels native job.
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.method, 'cancel');

      await store.setInterval(AutoUpdateInterval.every12Hours);
      expect(calls.last.method, 'schedule');
      expect(calls.last.arguments, {
        'interval': 'every12Hours',
        'wifiOnly': true,
        'chargingOnly': false,
      });

      await store.setBackgroundWifiOnly(false);
      await store.setBackgroundChargingOnly(true);
      expect(calls.last.method, 'schedule');
      expect(calls.last.arguments, {
        'interval': 'every12Hours',
        'wifiOnly': false,
        'chargingOnly': true,
      });

      await store.setInterval(AutoUpdateInterval.onLaunch);
      expect(calls.last.method, 'cancel');

      // Pending trigger consumption works once and returns null on second read.
      pendingTriggerMs = 1765100000000;
      final consumed = await scheduler.consumePendingTrigger();
      expect(consumed?.millisecondsSinceEpoch, 1765100000000);
      expect(await scheduler.consumePendingTrigger(), isNull);

      // Persists background constraint toggles across reloads.
      final reloaded = UpdateSettingsStore(backgroundScheduler: scheduler);
      await reloaded.load();
      expect(reloaded.backgroundWifiOnly, isFalse);
      expect(reloaded.backgroundChargingOnly, isTrue);
    });

    testWidgets(
      'UpdateSettingsScreen shows background constraints only for periodic cadence',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final store = UpdateSettingsStore(interval: AutoUpdateInterval.never);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.values.first,
              brightness: Brightness.dark,
            ),
            home: UpdateSettingsScreen(settingsStore: store),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Only on Wi-Fi'), findsNothing);
        expect(find.text('Only while charging'), findsNothing);

        await store.setInterval(AutoUpdateInterval.every12Hours);
        await tester.pumpAndSettle();

        expect(find.text('Only on Wi-Fi'), findsOneWidget);
        expect(find.text('Only while charging'), findsOneWidget);
      },
    );
  });

  group('Extension Repositories sheet UI & metadata', () {
    test('MihonRepoMetadata resolves explicit icon, GitHub avatar, and favicon',
        () {
      expect(
        MihonRepoMetadata.resolveIconUrl(
          'https://raw.githubusercontent.com/acme-org/manga-ext/repo/index.min.json',
        ),
        'https://github.com/acme-org.png?size=96',
      );
      expect(
        MihonRepoMetadata.resolveIconUrl(
          'https://readerteam.github.io/extensions/index.min.json',
        ),
        'https://github.com/readerteam.png?size=96',
      );
      expect(
        MihonRepoMetadata.resolveIconUrl(
          'https://extensions.example.org/repo/index.min.json',
          meta: const MihonRepoMetadata(
            name: 'Example Repo',
            iconUrl: 'logo.png',
          ),
        ),
        'https://extensions.example.org/repo/logo.png',
      );
      expect(
        MihonRepoMetadata.resolveIconUrl(
          'https://extensions.example.org/repo/index.min.json',
        ),
        'https://extensions.example.org/favicon.ico',
      );
    });

    test('MihonExtensionService fetches and persists repo.json display name',
        () async {
      SharedPreferences.setMockInitialValues({});
      const repoUrl =
          'https://raw.githubusercontent.com/sample-org/ext-repo/repo/index.min.json';
      const repoJsonUrl =
          'https://raw.githubusercontent.com/sample-org/ext-repo/repo/repo.json';

      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter({
          repoJsonUrl: (
            status: 200,
            body: jsonEncode({
              'meta': {
                'name': 'Sample Community Extensions',
                'website': 'https://sample-org.example.org',
              },
            }),
          ),
        });

      final service = MihonExtensionService(dio: dio);
      await service.initialize();
      final added = await service.addRepository(repoUrl);
      expect(added, isTrue);

      // Wait briefly for the non-blocking repo.json enrichment to settle.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.repoDisplayName(repoUrl), 'Sample Community Extensions');
      expect(
        service.repoIconUrl(repoUrl),
        'https://github.com/sample-org.png?size=96',
      );
    });

    testWidgets(
      'Extension Repositories sheet renders repo name, logo avatar, outlined field, and compact Add button',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        const repoUrl =
            'https://extensions.example.org/catalog/index.min.json';
        final service = MihonExtensionService();
        await service.initialize();
        await service.addRepository(repoUrl);
        service.cacheRepoMetadata(
          repoUrl,
          const MihonRepoMetadata(name: 'Community Manga Catalog'),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.values.first,
              brightness: Brightness.dark,
            ),
            home: ExtensionsScreen(service: service),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('extensions_more_menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage Repositories'));
        await tester.pumpAndSettle();

        expect(find.text('Extension Repositories'), findsOneWidget);
        // Displays actual repository name + full URL subtitle.
        expect(find.text('Community Manga Catalog'), findsOneWidget);
        expect(find.text(repoUrl), findsOneWidget);
        // Generic link icon replaced with repository logo/monogram avatar.
        expect(find.byIcon(Icons.link_rounded), findsNothing);

        // TextField has a visible OutlineInputBorder (not BorderSide.none).
        final textField = tester.widget<TextField>(find.byType(TextField));
        final enabledBorder = textField.decoration?.enabledBorder;
        expect(enabledBorder, isA<OutlineInputBorder>());
        expect(
          (enabledBorder! as OutlineInputBorder).borderSide,
          isNot(BorderSide.none),
        );

        // Compact Add button height.
        final addButtonFinder = find.widgetWithText(FilledButton, 'Add');
        expect(addButtonFinder, findsOneWidget);
        final addSize = tester.getSize(addButtonFinder);
        expect(addSize.height, lessThanOrEqualTo(42));

        // Invalid URL highlights border in AppColors.danger and shows inline error.
        await tester.enterText(find.byType(TextField), 'not-a-valid-url');
        await tester.tap(addButtonFinder);
        await tester.pumpAndSettle();

        expect(
          find.text('Enter a valid http(s) repository URL.'),
          findsOneWidget,
        );
        final errorField = tester.widget<TextField>(find.byType(TextField));
        final errEnabledBorder =
            errorField.decoration?.enabledBorder as OutlineInputBorder;
        expect(errEnabledBorder.borderSide.color, AppColors.danger);
      },
    );
  });
}
