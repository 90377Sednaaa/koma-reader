import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'app_keys.dart';
import 'models/appearance_settings.dart';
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
import 'services/app_lock_service.dart';
import 'services/app_version_service.dart';
import 'services/backup/library_key_migration.dart';
import 'services/bookmark_store.dart';
import 'services/chapter_store.dart';
import 'services/chapter_source.dart';
import 'services/connectivity_monitor.dart';
import 'services/crash_log_service.dart';
import 'services/download_cache_manager.dart';
import 'services/download_cleanup_prefs.dart';
import 'services/download_service.dart';
import 'services/download_store.dart';
import 'services/foreground_task_notification_manager.dart';
import 'services/koma_database.dart';
import 'services/local_progress_store.dart';
import 'services/manga_preferences.dart';
import 'services/metadata/manga_metadata_service.dart';
import 'services/metadata/suggestions_preferences.dart';
import 'services/mihon/mihon_extension_service.dart';
import 'services/mihon/mihon_source_adapter.dart';
import 'services/muted_updates_store.dart';
import 'services/onboarding_store.dart';
import 'services/read_event_store.dart';
import 'services/reader_prefs_store.dart';
import 'services/secure_screen_service.dart';
import 'services/update_known_store.dart';
import 'services/update_settings_store.dart';
import 'theme/cover_theme_service.dart';
import 'theme/app_theme.dart';
import 'widgets/app_lock_overlay.dart';

/// How long startup waits for the persisted appearance before painting
/// anyway (the in-flight load still applies whenever it resolves).
const _themeLoadTimeout = Duration(milliseconds: 150);

const MethodChannel _kStorageChannel = MethodChannel('koma/storage');

/// Scales Flutter's decoded bitmap cache budget by device total RAM so
/// 4–6 GB devices avoid Android LMK background kills while >=8 GB devices keep
/// the full 11-page reader working set warm.
@visibleForTesting
int recommendedImageCacheBytes(int totalRamBytes) {
  const gb = 1024 * 1024 * 1024;
  if (totalRamBytes <= 0) return 192 << 20;
  if (totalRamBytes <= 4 * gb) return 128 << 20;
  if (totalRamBytes <= 6 * gb) return 192 << 20;
  return 256 << 20;
}

Future<void> _tuneImageCacheForDeviceRam() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    final totalRam =
        await _kStorageChannel.invokeMethod<int>('getTotalRamBytes');
    if (totalRam != null && totalRam > 0) {
      PaintingBinding.instance.imageCache.maximumSizeBytes =
          recommendedImageCacheBytes(totalRam);
    }
  } catch (_) {
    // Non-fatal: keep the startup default budget.
  }
}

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

  // Right-size Flutter's decoded bitmap cache (scaled by device RAM on Android;
  // didHaveMemoryPressure trims caches under OS pressure).
  PaintingBinding.instance.imageCache.maximumSizeBytes = 192 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 800;
  unawaited(_tuneImageCacheForDeviceRam());

  final theme = ThemeProvider();
  final mangaPrefs = MangaPreferencesStore();
  final readEvents = ReadEventStore();
  final catalog = CatalogProvider(mangaPreferences: mangaPrefs);

  // Warm installed community extensions via the fast icon-less metadata path
  // and register all enabled adapters on CatalogProvider (Enabled Languages
  // filters browse/picker views via `visibleExtensionSources` without hiding
  // adapters from existing bookmarks, downloads, or chapter updates).
  var lastEnabledLanguages =
      Set<String>.of(MihonExtensionService.instance.enabledLanguages);
  var lastMultiLanguageEnabled =
      MihonExtensionService.instance.multiLanguageEnabled;

  Future<void> warmExtensions() async {
    try {
      final extService = MihonExtensionService.instance;
      await extService.initialize();
      await mangaPrefs.load();
      if (mangaPrefs.hasPersistedShowNsfw) {
        if (extService.showNsfw != mangaPrefs.showNsfw) {
          await extService.setShowNsfw(mangaPrefs.showNsfw);
        }
      } else if (extService.showNsfw) {
        await mangaPrefs.setShowNsfw(true);
      }
      unawaited(extService.checkForUpdatesIfDue());
      lastEnabledLanguages = Set<String>.of(extService.enabledLanguages);
      lastMultiLanguageEnabled = extService.multiLanguageEnabled;
      final installed = extService.installed;
      final adapters = <MihonSourceAdapter>[];
      for (final ext in installed) {
        for (final s in ext.sources) {
          if (!extService.isSourceEnabled(s.id)) {
            continue;
          }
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
    final extService = MihonExtensionService.instance;
    final installed = extService.installed;
    final adapters = <MihonSourceAdapter>[];
    for (final ext in installed) {
      for (final s in ext.sources) {
        if (!extService.isSourceEnabled(s.id)) {
          continue;
        }
        adapters.add(MihonSourceAdapter(
          sourceId: s.id,
          sourceName: s.name,
          baseUrl: s.baseUrl,
          lang: s.lang,
          service: extService,
        ));
      }
    }
    final currentLangs = extService.enabledLanguages;
    final currentMulti = extService.multiLanguageEnabled;
    final langsChanged = !setEquals(lastEnabledLanguages, currentLangs) ||
        lastMultiLanguageEnabled != currentMulti;
    if (langsChanged) {
      lastEnabledLanguages = Set<String>.of(currentLangs);
      lastMultiLanguageEnabled = currentMulti;
    }
    final nsfwChanged = extService.showNsfw != mangaPrefs.showNsfw;
    if (nsfwChanged) {
      unawaited(mangaPrefs.setShowNsfw(extService.showNsfw));
    }
    unawaited(catalog.registerExtensionSources(adapters).then((_) {
      if (langsChanged) {
        catalog.notifyExtensionFilterChanged();
      }
      if (nsfwChanged) {
        catalog.notifyMangaPreferencesChanged();
      }
    }).catchError((Object e) {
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
  connectivity.onOnline.listen((_) {
    downloads.service.onConnectivityChanged();
  });

  // Shared with BookmarkProvider so the one-time key migration and the
  // provider's in-memory mirror stay on the same instance (a write through a
  // second BookmarkStore would never reach the provider's stream).
  final bookmarkStore = BookmarkStore();
  final localProgress = LocalProgressStore();

  final bootstrap = AppBootstrap(
    loadTheme: theme.load,
    loadMangaPrefs: mangaPrefs.load,
    loadPrimarySource: catalog.loadPrimarySource,
    primarySourceId: () => catalog.primarySourceId,
    warmExtensions: warmExtensions,
    loadOnboarding: () => OnboardingStore.instance.load(
      hasExistingUserData: () async {
        final extService = MihonExtensionService.instance;
        if (extService.repositories.isNotEmpty ||
            extService.installed.isNotEmpty) {
          return true;
        }
        final saved = await bookmarkStore.loadBookmarks();
        return saved.isNotEmpty;
      },
    ),
    prefsTimeout: _themeLoadTimeout,
    backgroundTasks: [
      CrashLogService.instance.init,
      // One chained task, not three parallel ones: the reading log has to be
      // loaded before it is re-keyed, and the migration has to finish before
      // the download service initializes (its orphan sweep deletes any
      // directory the registry no longer references).
      () async {
        // Let the first Home frames paint smoothly before starting SQLite
        // migration and download-registry initialization.
        await Future<void>.delayed(const Duration(milliseconds: 350));
        await readEvents.load();
        final report = await LibraryKeyMigration(
          bookmarks: bookmarkStore,
          localProgress: localProgress,
          readEvents: readEvents,
          known: UpdateKnownStore(),
          muted: MutedUpdatesStore(),
          readerPrefs: ReaderPrefsStore(),
          chapters: ChapterStore(),
          downloads: downloads.store,
          downloadsRoot: _downloadsRoot,
        ).run();
        if (report.didWork) {
          debugPrint('Library key migration: $report');
        }
        await downloads.service.initialize();
        unawaited(downloads.service.restorePersistedQueue());
        // Best-effort startup orphan cleanup keeps `updates` and `chapters`
        // lean even if a previous session terminated mid-removal.
        try {
          final activeKeys =
              (await bookmarkStore.loadBookmarks()).map((b) => b.key).toSet();
          await localProgress.load();
          final progressKeys =
              localProgress.entries().map((b) => b.key).toSet();
          await KomaDatabase.instance.cleanupOrphanRows(
            activeBookmarkKeys: activeKeys,
            preservedProgressKeys: progressKeys,
          );
        } catch (_) {}
      },
      () async => connectivity.start(),
      AppVersionService.instance.init,
      DownloadCleanupPrefs.instance.load,
      SuggestionsPreferences.instance.load,
      () => ReaderPrefsStore().load(),
    ],
  );
  unawaited(bootstrap.start());
  // Warm cached metadata & filter classifications (`src:*` / `flt:*`) alongside
  // boot so Frame 0 of Home already knows previously classified Manhwa/Manhua
  // and `useAniListMetadata` is hydrated before feed prefetching begins.
  unawaited(MangaMetadataService.instance.preload());

  // Apply FLAG_SECURE and load App Lock state once during cold boot so the
  // lock engages at launch (never mid-session when opening Settings).
  unawaited(SecureScreenService.instance.load());
  unawaited(AppLockService.instance.load());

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
    bookmarkStore: bookmarkStore,
    localProgress: localProgress,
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

/// Downloads live under the app documents directory. Resolved through one
/// shared function so the download service and the key migration can never
/// disagree about the layout they are moving files between.
Future<Directory> _downloadsRoot() async {
  final docs = await getApplicationDocumentsDirectory();
  return Directory('${docs.path}/downloads');
}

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
    rootResolver: _downloadsRoot,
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
    this.bookmarkStore,
    this.localProgress,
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

  /// Shared with the one-time key migration so the provider's mirror and the
  /// migration agree on a single store instance (and therefore one stream).
  final BookmarkStore? bookmarkStore;
  final LocalProgressStore? localProgress;

  @override
  State<KomaApp> createState() => _KomaAppState();
}

class _KomaAppState extends State<KomaApp> with WidgetsBindingObserver {
  void _deleteDownloadedChapter(String key, String chapterId) {
    if (!widget.downloads.service.store.isDownloaded(key, chapterId)) {
      return;
    }
    unawaited(widget.downloads.service.deleteChapter(key, chapterId));
  }

  late final UpdatesProvider _updates = UpdatesProvider(
    settingsStore: UpdateSettingsStore.instance,
  )..loadPersisted();

  late final BookmarkProvider _bookmarks = BookmarkProvider(
    store: widget.bookmarkStore,
    localProgress: widget.localProgress,
    readEvents: widget.readEvents,
    onBookmarkRemoved: (key) {
      widget.downloads.service.deleteTitle(key);
      unawaited(_updates.removeByKey(key));
    },
    onChapterCompleted: (key, chapterId, {required bool isPinned}) {
      unawaited(_updates.clearCompletedChapter(key, chapterId));
      final cleanup = DownloadCleanupPrefs.instance;
      if (!cleanup.shouldDelete(isPinned: isPinned)) {
        return;
      }
      if (!widget.downloads.service.store.isDownloaded(key, chapterId)) {
        return;
      }
      if (cleanup.isActiveChapter(key, chapterId)) {
        cleanup.deferDelete(key, chapterId);
        return;
      }
      unawaited(widget.downloads.service.deleteChapter(key, chapterId));
    },
  )..startListening();

  @override
  void initState() {
    super.initState();
    DownloadCleanupPrefs.instance.onDeleteChapter = _deleteDownloadedChapter;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.connectivity.refresh());
    }
  }

  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  @override
  void dispose() {
    if (DownloadCleanupPrefs.instance.onDeleteChapter ==
        _deleteDownloadedChapter) {
      DownloadCleanupPrefs.instance.onDeleteChapter = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _updates.dispose();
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
        ChangeNotifierProvider<UpdatesProvider>.value(value: _updates),
        ChangeNotifierProvider<BookmarkProvider>.value(value: _bookmarks),
        ChangeNotifierProxyProvider2<CatalogProvider, BookmarkProvider,
            TrackerProvider>(
          create: (_) => TrackerProvider(
            connectivityMonitor: widget.connectivity,
          )..startListening(),
          update: (_, catalog, bookmarks, tracker) {
            final t = tracker ??
                TrackerProvider(
                  catalog: catalog,
                  bookmarks: bookmarks,
                  connectivityMonitor: widget.connectivity,
                );
            t.attach(catalog: catalog, bookmarks: bookmarks);
            if (!t.isListening) t.startListening();
            return t;
          },
        ),
      ],
      child: Selector<
          ThemeProvider,
          ({
            AppThemePreset preset,
            ThemeMode mode,
            bool pureBlack,
            Color? customPrimary,
            Color? customSecondary,
            Color? customSurface,
            Color? customBackground,
            bool tintSurfaces,
            CoverPaletteStyle customPaletteStyle,
            AppFontSize fontSize,
          })>(
        selector: (_, theme) => (
          preset: theme.preset,
          mode: theme.themeMode,
          pureBlack: theme.pureBlack,
          customPrimary: theme.customPrimary,
          customSecondary: theme.customSecondary,
          customSurface: theme.customSurface,
          customBackground: theme.customBackground,
          tintSurfaces: theme.tintSurfaces,
          customPaletteStyle: theme.customPaletteStyle,
          fontSize: theme.fontSize,
        ),
        builder: (context, t, _) => MaterialApp(
          navigatorKey: rootNavigatorKey,
          restorationScopeId: 'koma',
          title: 'Koma',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.buildTheme(
            preset: t.preset,
            brightness: Brightness.light,
            customPrimary: t.customPrimary,
            customSecondary: t.customSecondary,
            customSurface: t.customSurface,
            customBackground: t.customBackground,
            tintSurfaces: t.tintSurfaces,
            paletteStyle: t.customPaletteStyle,
          ),
          darkTheme: AppTheme.buildTheme(
            preset: t.preset,
            brightness: Brightness.dark,
            pureBlack: t.pureBlack,
            customPrimary: t.customPrimary,
            customSecondary: t.customSecondary,
            customSurface: t.customSurface,
            customBackground: t.customBackground,
            tintSurfaces: t.tintSurfaces,
            paletteStyle: t.customPaletteStyle,
          ),
          themeMode: t.mode,
          themeAnimationDuration: Duration.zero,
          builder: (context, child) {
            final scale = t.fontSize.scaleFactor;
            final content = AppLockOverlay(
              child: child ?? const SizedBox.shrink(),
            );
            if (scale == null) return content;
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
              ),
              child: content,
            );
          },
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          onUnknownRoute: (settings) => PageRouteBuilder<void>(
            settings: settings,
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (context, _, _) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final nav = Navigator.maybeOf(context);
                if (nav != null && nav.canPop()) {
                  nav.pop();
                }
              });
              return const SizedBox.shrink();
            },
          ),
          home: boot == null
              ? const RootScreen()
              : ListenableBuilder(
                  listenable: boot,
                  builder: (_, _) => RootScreen(
                    ready: boot.isReady,
                    needsOnboarding: OnboardingStore.instance.needsOnboarding,
                  ),
                ),
        ),
      ),
    );
  }
}
