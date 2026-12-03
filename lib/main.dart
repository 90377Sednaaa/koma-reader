import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'providers/bookmark_provider.dart';
import 'providers/catalog_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/tracker_provider.dart';
import 'providers/updates_provider.dart';
import 'screens/detail/detail_screen.dart';
import 'screens/profile/download_queue_screen.dart';
import 'screens/root_screen.dart';
import 'screens/splash_screen.dart';
import 'services/app_bootstrap.dart';
import 'services/app_version_service.dart';
import 'services/chapter_source.dart';
import 'services/connectivity_monitor.dart';
import 'services/crash_log_service.dart';
import 'services/download_cache_manager.dart';
import 'services/download_service.dart';
import 'services/download_store.dart';
import 'services/foreground_task_notification_manager.dart';
import 'services/manga_preferences.dart';
import 'services/mihon/mihon_extension_service.dart';
import 'services/mihon/mihon_source_adapter.dart';
import 'services/read_event_store.dart';
import 'services/update_settings_store.dart';
import 'theme/app_theme.dart';

/// How long startup waits for the persisted appearance before painting
/// anyway (the in-flight load still applies whenever it resolves).
const _themeLoadTimeout = Duration(milliseconds: 150);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Wire global error handlers immediately so any boot-time failure is captured.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    CrashLogService.instance.recordFlutterError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    CrashLogService.instance.recordError(error, stack, tag: 'Uncaught');
    return true;
  };

  // Right-size Flutter's decoded bitmap cache (180 MB / 800 entries) so
  // catalogs and reader pages stay smooth without spiking Android LMK pressure
  // on 3-4 GB devices; didHaveMemoryPressure trims caches under OS pressure.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 180 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 800;

  final theme = ThemeProvider();
  final mangaPrefs = MangaPreferencesStore();
  final readEvents = ReadEventStore();
  final catalog = CatalogProvider(mangaPreferences: mangaPrefs);

  // Warm installed community extensions via the fast icon-less metadata path
  // and register enabled adapters on CatalogProvider.
  Future<void> warmExtensions() async {
    try {
      final extService = MihonExtensionService.instance;
      await extService.initialize();
      final installed = extService.installed;
      final adapters = <MihonSourceAdapter>[];
      for (final ext in installed) {
        for (final s in ext.sources) {
          if (!extService.isSourceEnabled(s.id)) continue;
          adapters.add(MihonSourceAdapter(
            sourceId: s.id,
            sourceName: s.name,
            baseUrl: s.baseUrl,
            lang: s.lang,
            service: extService,
          ));
        }
      }
      if (adapters.isNotEmpty) {
        await catalog.registerExtensionSources(adapters);
      }
    } catch (e) {
      debugPrint('Startup extension pre-warm error: $e');
    }
  }

  // Reactive listener: automatically keeps catalog synchronized when extensions mutate.
  MihonExtensionService.instance.addListener(() {
    final installed = MihonExtensionService.instance.installed;
    final adapters = <MihonSourceAdapter>[];
    for (final ext in installed) {
      for (final s in ext.sources) {
        if (!MihonExtensionService.instance.isSourceEnabled(s.id)) continue;
        adapters.add(MihonSourceAdapter(
          sourceId: s.id,
          sourceName: s.name,
          baseUrl: s.baseUrl,
          lang: s.lang,
          service: MihonExtensionService.instance,
        ));
      }
    }
    unawaited(catalog.registerExtensionSources(adapters).catchError((Object e) {
      debugPrint('Extension source resync failed: $e');
    }));
  });

  // Construct the offline download stack synchronously; disk/directory init
  // runs in AppBootstrap's non-blocking background lane.
  final downloads = _buildDownloadStack(
    sources: List<ChapterSource>.of(catalog.sources),
    sourceResolver: catalog.sourceFor,
  );
  final connectivity = ConnectivityMonitor();

  final bootstrap = AppBootstrap(
    loadTheme: theme.load,
    loadMangaPrefs: mangaPrefs.load,
    loadPrimarySource: catalog.loadPrimarySource,
    primarySourceId: () => catalog.primarySourceId,
    warmExtensions: warmExtensions,
    prefsTimeout: _themeLoadTimeout,
    backgroundTasks: [
      CrashLogService.instance.init,
      readEvents.load,
      downloads.service.initialize,
      () async => connectivity.start(),
      AppVersionService.instance.init,
    ],
  );
  unawaited(bootstrap.start());

  // Pre-compile the inline splash SVGs before runApp() so Frame 0 of
  // SplashScreen renders immediately without blank isolate frames.
  await SplashScreen.precacheVectors();

  // Mount Flutter immediately so Frame 0 paints SplashScreen while AppBootstrap
  // completes local preferences and extension warmup in the background.
  runApp(KomaApp(
    bootstrap: bootstrap,
    theme: theme,
    catalog: catalog,
    mangaPrefs: mangaPrefs,
    readEvents: readEvents,
    downloads: downloads,
    connectivity: connectivity,
  ));
}

/// Downloads stack created once per app run.
class DownloadStack {
  DownloadStack({
    required this.store,
    required this.service,
  });

  final DownloadStore store;
  final DownloadService service;
}

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

DownloadStack _buildDownloadStack({
  List<ChapterSource>? sources,
  ChapterSource? Function(String id)? sourceResolver,
}) {
  final store = DownloadStore();
  final catalogSources = sources ?? CatalogProvider().sources;
  final notificationManager = ForegroundTaskNotificationManager(
    onOpenQueue: () {
      rootNavigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => const DownloadQueueScreen()),
      );
    },
  );

  final service = DownloadService(
    store: store,
    rootResolver: () async {
      final docs = await getApplicationDocumentsDirectory();
      return Directory('${docs.path}/downloads');
    },
    deferInit: true,
    sources: catalogSources,
    sourceResolver: sourceResolver,
    notificationManager: notificationManager,
  );

  notificationManager.onPause = () => service.pause();
  notificationManager.onResume = () => service.resume();
  notificationManager.onCancel = () => unawaited(service.clearQueue());
  DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
    store: store,
    rootProvider: () => service.resolvedRoot,
  );
  return DownloadStack(
    store: store,
    service: service,
  );
}

class KomaApp extends StatefulWidget {
  const KomaApp({
    super.key,
    this.bootstrap,
    required this.theme,
    this.catalog,
    required this.mangaPrefs,
    required this.readEvents,
    required this.downloads,
    required this.connectivity,
  });

  /// Startup coordinator; null in tests that mount [KomaApp] directly.
  final AppBootstrap? bootstrap;

  /// Preloaded by [main] - reused here via `.value` so the same instance
  /// that awaited the disk read backs the widget tree.
  final ThemeProvider theme;
  final CatalogProvider? catalog;

  /// Preloaded by [main] and handed to [CatalogProvider] so browse
  /// filtering is live in production, not only in tests that inject it.
  final MangaPreferencesStore mangaPrefs;

  /// Preloaded by [main] and handed to [BookmarkProvider] so completed
  /// chapters land in the log the stats screen reads.
  final ReadEventStore readEvents;

  /// Offline reading stack (registry + queue), created once in [main].
  final DownloadStack downloads;

  /// Network connectivity watcher.
  final ConnectivityMonitor connectivity;

  @override
  State<KomaApp> createState() => _KomaAppState();
}

class _KomaAppState extends State<KomaApp> with WidgetsBindingObserver {
  late final BookmarkProvider _bookmarks = BookmarkProvider(
    readEvents: widget.readEvents,
    onBookmarkRemoved: widget.downloads.service.deleteTitle,
  )..startListening();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bookmarks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final boot = widget.bootstrap;
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<DownloadService>.value(
            value: widget.downloads.service),
        if (widget.catalog != null)
          ChangeNotifierProvider<CatalogProvider>.value(value: widget.catalog!)
        else
          ChangeNotifierProvider(
            create: (_) =>
                CatalogProvider(mangaPreferences: widget.mangaPrefs)
                  ..loadPrimarySource(),
          ),
        ChangeNotifierProvider<ThemeProvider>.value(value: widget.theme),
        Provider<ConnectivityMonitor>.value(value: widget.connectivity),
        ChangeNotifierProvider<UpdateSettingsStore>.value(
            value: UpdateSettingsStore.instance..load()),
        ChangeNotifierProvider(
            create: (_) => UpdatesProvider(
                  settingsStore: UpdateSettingsStore.instance,
                )..loadPersisted()),
        ChangeNotifierProvider<BookmarkProvider>.value(value: _bookmarks),
        ChangeNotifierProxyProvider2<CatalogProvider, BookmarkProvider,
            TrackerProvider>(
          create: (_) => TrackerProvider()..startListening(),
          update: (_, catalog, bookmarks, tracker) {
            final t = tracker ??
                TrackerProvider(catalog: catalog, bookmarks: bookmarks);
            t.attach(catalog: catalog, bookmarks: bookmarks);
            if (!t.isListening) t.startListening();
            return t;
          },
        ),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, theme, _) => MaterialApp(
          navigatorKey: rootNavigatorKey,
          restorationScopeId: 'koma',
          title: 'Koma',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.buildTheme(
            preset: theme.preset,
            brightness: Brightness.light,
            customPrimary: theme.customPrimary,
          ),
          darkTheme: AppTheme.buildTheme(
            preset: theme.preset,
            brightness: Brightness.dark,
            pureBlack: theme.pureBlack,
            customPrimary: theme.customPrimary,
          ),
          themeMode: theme.themeMode,
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          home: boot == null
              ? const RootScreen()
              : ListenableBuilder(
                  listenable: boot,
                  builder: (_, _) => RootScreen(ready: boot.isReady),
                ),
        ),
      ),
    );
  }
}
