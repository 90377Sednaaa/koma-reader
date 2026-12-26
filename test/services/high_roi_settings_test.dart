import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/profile/data_storage_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/screens/profile/settings_screen.dart';
import 'package:koma/screens/profile/settings_search_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/download_cleanup_prefs.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/services/secure_screen_service.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await MihonExtensionService.instance.setEnabledLanguages(const {});
    await MihonExtensionService.instance.setMultiLanguageEnabled(true);
    await MihonExtensionService.instance.setGlobalIncognito(false);
    await MihonExtensionService.instance.setDohProvider('off');
    await SecureScreenService.instance.setMode(SecureScreenMode.off);
    await DownloadCleanupPrefs.instance.setAutoDeleteAfterReading(false);
    await DownloadCleanupPrefs.instance.setKeepPinnedChapter(true);
    DownloadCleanupPrefs.instance.resetSessionForTesting();
  });

  group('Enabled languages filter', () {
    test('empty set allows every language; explicit set filters non-meta languages',
        () async {
      final service = MihonExtensionService();
      await service.initialize();

      expect(service.enabledLanguages, isEmpty);
      expect(service.isLanguageEnabled('en'), isTrue);
      expect(service.isLanguageEnabled('id'), isTrue);
      expect(service.isLanguageEnabled('ja'), isTrue);

      await service.setEnabledLanguages({'EN', 'id'});
      expect(service.enabledLanguages, {'en', 'id'});
      expect(service.isLanguageEnabled('en'), isTrue);
      expect(service.isLanguageEnabled('id'), isTrue);
      expect(service.isLanguageEnabled('ja'), isFalse);
      // Meta/multi-language sources stay accessible by default, and can be toggled off.
      expect(service.isLanguageEnabled('all'), isTrue);
      expect(service.isLanguageEnabled('multi'), isTrue);

      await service.setMultiLanguageEnabled(false);
      expect(service.isLanguageEnabled('all'), isFalse);
      expect(service.isLanguageEnabled('multi'), isFalse);
      expect(service.isLanguageEnabled('en'), isTrue);

      // Persists across a fresh service instance.
      final reloaded = MihonExtensionService();
      await reloaded.initialize();
      expect(reloaded.enabledLanguages, {'en', 'id'});
      expect(reloaded.multiLanguageEnabled, isFalse);
      expect(reloaded.isLanguageEnabled('all'), isFalse);
      expect(reloaded.isLanguageEnabled('fr'), isFalse);
    });

    test(
        'CatalogProvider filters visibleExtensionSources without breaking sourceFor for hidden languages',
        () async {
      final extService = MihonExtensionService();
      await extService.initialize();
      await extService.setEnabledLanguages({'en'});

      final catalog = CatalogProvider();
      addTearDown(catalog.dispose);

      final enAdapter = MihonSourceAdapter(
        sourceId: '101',
        sourceName: 'MultiSite',
        baseUrl: 'https://example.test',
        lang: 'en',
        service: extService,
      );
      final idAdapter = MihonSourceAdapter(
        sourceId: '102',
        sourceName: 'MultiSite',
        baseUrl: 'https://example.test',
        lang: 'id',
        service: extService,
      );

      await catalog.registerExtensionSources([enAdapter, idAdapter]);

      // Hidden language is excluded from browse/picker lists...
      expect(catalog.visibleExtensionSources.map((s) => s.id), ['mihon_101']);
      expect(
        catalog.visibleOrderedSources.any((s) => s.id == 'mihon_102'),
        isFalse,
      );
      // ...but still resolves for existing library bookmarks, downloads, and updates.
      expect(catalog.sourceFor('mihon_102'), same(idAdapter));

      // If the hidden-language source is currently the primary source, it stays visible.
      await catalog.setPrimarySource('mihon_102');
      expect(
        catalog.visibleExtensionSources.map((s) => s.id),
        containsAll(['mihon_101', 'mihon_102']),
      );
    });
  });

  group('HTTP cache clearing preserves cookies', () {
    const mihonChannel = MethodChannel('koma/test_mihon_cache');
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mihonChannel, (call) async {
        calls.add(call);
        if (call.method == 'getInstalledExtensions') return <dynamic>[];
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mihonChannel, null);
    });

    test('clearHttpAndPageCache passes clearCookies: false to native clearCache',
        () async {
      final service = MihonExtensionService(channel: mihonChannel);
      await service.initialize();

      await service.clearHttpAndPageCache();

      final clearCall = calls.where((c) => c.method == 'clearCache').toList();
      expect(clearCall, hasLength(1));
      expect(clearCall.single.arguments, {'clearCookies': false});
    });
  });

  group('SecureScreenService', () {
    const testChannel = MethodChannel('koma/test_security');
    late List<bool> appliedFlags;

    setUp(() {
      appliedFlags = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'setSecureScreen') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          appliedFlags.add(args['enabled'] == true);
          return true;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, null);
    });

    test('reacts to mode changes and live Incognito toggles', () async {
      final ext = MihonExtensionService();
      await ext.initialize();
      final secure = SecureScreenService(channel: testChannel, extensions: ext);
      addTearDown(secure.dispose);

      await secure.load();
      expect(appliedFlags, [false]);

      await secure.setMode(SecureScreenMode.always);
      expect(appliedFlags.last, isTrue);

      await secure.setMode(SecureScreenMode.incognitoOnly);
      expect(appliedFlags.last, isFalse);

      await ext.setGlobalIncognito(true);
      await Future<void>.microtask(() {});
      expect(appliedFlags.last, isTrue);

      await ext.setGlobalIncognito(false);
      await Future<void>.microtask(() {});
      expect(appliedFlags.last, isFalse);

      // Per-extension incognito must also trigger FLAG_SECURE under incognitoOnly.
      await ext.setExtensionIncognito('eu.kanade.tachiyomi.extension.en.demo', true);
      await Future<void>.microtask(() {});
      expect(appliedFlags.last, isTrue);

      await ext.setExtensionIncognito('eu.kanade.tachiyomi.extension.en.demo', false);
      await Future<void>.microtask(() {});
      expect(appliedFlags.last, isFalse);
    });

    test('retries apply after a transient channel failure', () async {
      var shouldFail = true;
      final retries = <bool>[];
      const flakyChannel = MethodChannel('koma/test_flaky_security');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(flakyChannel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (shouldFail) {
          throw PlatformException(code: 'NO_ACTIVITY');
        }
        retries.add(args['enabled'] == true);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(flakyChannel, null);
      });

      final ext = MihonExtensionService();
      await ext.initialize();
      final secure =
          SecureScreenService(channel: flakyChannel, extensions: ext);
      addTearDown(secure.dispose);

      // First attempt fails -> must NOT latch `_lastApplied`.
      await secure.setMode(SecureScreenMode.always);
      expect(retries, isEmpty);

      // Subsequent attempt succeeds -> invokes native channel.
      shouldFail = false;
      await secure.apply();
      expect(retries, [true]);
    });
  });

  group('DownloadCleanupPrefs & BookmarkProvider completion hook', () {
    test('shouldDelete respects autoDeleteAfterReading and keepPinnedChapter',
        () async {
      final prefs = DownloadCleanupPrefs();
      await prefs.load();

      expect(prefs.shouldDelete(isPinned: false), isFalse);

      await prefs.setAutoDeleteAfterReading(true);
      expect(prefs.shouldDelete(isPinned: false), isTrue);
      expect(prefs.shouldDelete(isPinned: true), isFalse);

      await prefs.setKeepPinnedChapter(false);
      expect(prefs.shouldDelete(isPinned: true), isTrue);
    });

    test('defers deleting the active reader chapter until switch or close',
        () async {
      final prefs = DownloadCleanupPrefs();
      await prefs.setAutoDeleteAfterReading(true);
      final deleted = <(String, String)>[];
      prefs.onDeleteChapter = (key, chId) => deleted.add((key, chId));

      final readerA = Object();
      final readerB = Object();

      prefs.setActiveChapter(owner: readerA, key: 'mal77', chapterId: 'ch-1');
      expect(prefs.isActiveChapter('mal77', 'ch-1'), isTrue);

      // Completed while still open on screen -> deferred, not deleted yet.
      prefs.deferDelete('mal77', 'ch-1');
      expect(deleted, isEmpty);

      // Switching to chapter 2 immediately drains ch-1.
      prefs.setActiveChapter(owner: readerA, key: 'mal77', chapterId: 'ch-2');
      expect(deleted, [('mal77', 'ch-1')]);

      // Deferring ch-2 and having an unrelated owner call clearActiveChapter
      // must NOT drain ch-2.
      prefs.deferDelete('mal77', 'ch-2');
      prefs.clearActiveChapter(owner: readerB);
      expect(deleted, [('mal77', 'ch-1')]);

      // Disposing readerA drains ch-2.
      prefs.clearActiveChapter(owner: readerA);
      expect(deleted, [('mal77', 'ch-1'), ('mal77', 'ch-2')]);
    });

    test('BookmarkProvider invokes onChapterCompleted with pinned flag',
        () async {
      final completed = <(String, String, bool)>[];
      final provider = BookmarkProvider(
        store: BookmarkStore.inMemory(),
        localProgress: LocalProgressStore(),
        onChapterCompleted: (key, chapterId, {required bool isPinned}) {
          completed.add((key, chapterId, isPinned));
        },
      );
      addTearDown(provider.dispose);

      const manga = Manga(id: 77, title: 'Dandadan', coverUrl: '');
      await provider.saveProgress(
        manga: manga,
        chapterId: 'ch-1',
        chapterLabel: 'Chapter 1',
        chapterIndex: 0,
        page: 19,
        totalPages: 20,
        chapterCompleted: true,
      );

      expect(completed, [('mal77', 'ch-1', false)]);
    });
  });

  group('DataStorageScreen cache breakdown & clearing', () {
    testWidgets('shows live cache sizes and clears each bucket independently',
        (tester) async {
      var coverBytes = 2 * 1024 * 1024;
      var readerBytes = 5 * 1024 * 1024;
      var httpBytes = 512 * 1024;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: DataStorageScreen(
            coverBytesLoader: () async => coverBytes,
            readerBytesLoader: () async => readerBytes,
            httpBytesLoader: () async => httpBytes,
            onClearCovers: () async => coverBytes = 0,
            onClearReader: () async => readerBytes = 0,
            onClearHttp: () async => httpBytes = 0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Clear cover cache'), findsOneWidget);
      expect(find.text('2.0 MB cached'), findsOneWidget);
      expect(find.text('Clear reader cache'), findsOneWidget);
      expect(find.text('5.0 MB cached'), findsOneWidget);
      expect(find.text('Clear HTTP & page cache'), findsOneWidget);
      expect(
        find.text('512 KB cached • Extension responses & page lists'),
        findsOneWidget,
      );

      await tester.tap(find.text('Clear cover cache'));
      await tester.pumpAndSettle();
      expect(find.text('Empty'), findsOneWidget);
      expect(find.text('Cover cache cleared'), findsOneWidget);

      await tester.tap(find.text('Clear HTTP & page cache'));
      await tester.pumpAndSettle();
      expect(
        find.text('Empty • Extension responses & page lists'),
        findsOneWidget,
      );
    });
  });

  group('SettingsScreen new controls', () {
    testWidgets('lets user select DNS over HTTPS and Secure screen modes',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => CatalogProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Enabled languages'), findsOneWidget);
      expect(find.text('All languages'), findsOneWidget);
      expect(find.text('Extension store'), findsOneWidget);
      expect(find.text('Secure screen'), findsOneWidget);
      expect(find.text('DNS over HTTPS'), findsOneWidget);
      expect(find.text('Clear cookies & WebView data'), findsOneWidget);

      // Pick Only in Incognito for Secure screen.
      await tester.tap(find.text('Secure screen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Only in Incognito'));
      await tester.pumpAndSettle();
      expect(SecureScreenService.instance.mode, SecureScreenMode.incognitoOnly);

      // Pick Google for DNS over HTTPS.
      await tester.tap(find.text('DNS over HTTPS'));
      await tester.pumpAndSettle();
      expect(find.text('Cloudflare'), findsOneWidget);
      expect(find.text('Google'), findsOneWidget);
      await tester.tap(find.text('Google'));
      await tester.pumpAndSettle();
      expect(find.text('Google'), findsOneWidget);
      expect(
        await MihonExtensionService.instance.getDohProvider(),
        'google',
      );
    });

    testWidgets(
        'Extension store and Enabled languages open their dedicated pages',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => CatalogProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('settings_extension_store_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Extension Repositories'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('settings_enabled_languages_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Multi'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
    });

    testWidgets(
        'SettingsSearchScreen uses borderless App Bar search and indexes Extension store',
        (tester) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => CatalogProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const SettingsSearchScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('settings_search_field')),
      );
      expect(field.decoration?.filled, isFalse);
      expect(field.decoration?.border, InputBorder.none);
      expect(field.decoration?.enabledBorder, InputBorder.none);
      expect(field.decoration?.focusedBorder, InputBorder.none);

      await tester.enterText(
        find.byKey(const ValueKey('settings_search_field')),
        'extension store',
      );
      await tester.pumpAndSettle();
      expect(find.text('Extension store'), findsOneWidget);
    });

    testWidgets('ProfileScreen shows Help button wired to troubleshooting docs URL',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      expect(
        kKomaHelpUrl,
        'https://koma-site.sedna90377.workers.dev/docs/guides/troubleshooting/common-issues/',
      );

      final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ChangeNotifierProvider(create: (_) => CatalogProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const ProfileScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('profile_help_tile')), findsOneWidget);
      expect(find.text('Help'), findsOneWidget);
      expect(find.text('Troubleshooting & common issues'), findsOneWidget);
    });
  });
}
