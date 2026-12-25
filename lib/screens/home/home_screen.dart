import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../models/manga.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/app_update_service.dart';
import '../../services/app_version_service.dart';
import '../../services/background_update_scheduler.dart';
import '../../services/backup/auto_backup_service.dart';
import '../../services/bookmark_source_entry.dart';
import '../../services/connectivity_monitor.dart';
import '../../services/feed_config_store.dart';
import '../../services/koma_expressions.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/read_event_store.dart' show ReadEventEntry;
import '../../services/update_notification_service.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/glass/glass.dart';
import '../../services/chapter_source.dart';
import '../extensions/extensions_screen.dart';
import '../search/search_screen.dart';
import '../search/unified_feed_controller.dart';
import '../search/unified_feed_view.dart';
import '../updates/updates_screen.dart';
import 'catalog_list_screen.dart';
import '../../widgets/glow_button.dart';
import '../../widgets/home_source_switcher_pill.dart';
import '../../widgets/app_update_dialog.dart';
import '../../widgets/koma_mark.dart';
import '../../widgets/pressable.dart';
import '../../widgets/section_header.dart';
import '../../widgets/shell_metrics.dart';
import '../../widgets/standalone_onboarding_card.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/source_entry_rail.dart';
import '../../widgets/stagger_in.dart';
import '../../widgets/unfold_home_banner.dart';
import '../unfold/unfold_archive_screen.dart';
import '../unfold/unfold_models.dart';
import '../unfold/unfold_pipeline.dart';
import '../unfold/unfold_story_screen.dart';

/// Merged Home hub: swipeable **Feed** (default, with Continue Reading and
/// pinned multi-source rails) and **Discover** (compact catalog search & browse).
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.onExplore,
    this.pageRequest,
  });

  /// Invoked when the user taps an action that should switch shell tabs
  /// (e.g. index `2` = Updates).
  final ValueChanged<int>? onExplore;

  /// Optional external signal requesting a page switch inside Home (`0` = Feed,
  /// `1` = Discover), e.g. from Library's empty-state CTA.
  final ValueNotifier<int>? pageRequest;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  bool _autoCheckedUpdates = false;
  bool _startupUpdateInFlight = false;

  /// Guards exactly-once scheduling: one pending reload callback at a time,
  /// regardless of how many dependency passes fire while it is in flight.
  bool _reloadScheduled = false;

  /// Source id the current feed was loaded for. Home lives inside an
  /// [IndexedStack], so it never re-runs [initState] after tab switches --
  /// preference changes are detected here instead.
  String? _loadedSourceId;

  bool _recommendedReloadPending = false;
  BookmarkProvider? _bookmarkProviderForRecommended;
  VoidCallback? _recommendedListener;

  /// The one-shot "bookmarks finally arrived" listener. Stored so it can
  /// be removed in dispose - an anonymous addListener on a long-lived
  /// provider leaks a context-capturing closure on every mount.
  BookmarkProvider? _autoUpdateProvider;
  VoidCallback? _autoUpdateListener;

  /// Defers background update sweeps and auto-backup until after Home's first
  /// paint + catalog revalidation settle, keeping cold boot smooth.
  Timer? _deferredMaintenanceTimer;
  bool _deferredMaintenanceReady = false;
  StreamSubscription<bool>? _connectivitySub;
  bool _connectivityBound = false;

  static const double _kHomeHeaderHeight = 54.0;

  /// Tracks the active sub-page inside Home (`0` = Feed, `1` = Discover).
  late final PageController _pageController = PageController(initialPage: 0);
  int _activePage = 0;
  final ValueNotifier<bool> _feedScrolledNotifier = ValueNotifier<bool>(false);
  final UnifiedFeedController _feedController = UnifiedFeedController();
  final FocusNode _discoverFocus = FocusNode();
  final ValueNotifier<({String sourceId, SourceFeed? feed})?>
      _discoverOpenRequest = ValueNotifier(null);
  bool _didLoadFeed = false;

  void _handleExternalPageRequest() {
    final target = widget.pageRequest?.value;
    if (target == null || !mounted) return;
    if (target == 1) {
      _switchToPage(1, focusSearch: false);
    } else if (target == 0) {
      _switchToPage(0);
    }
  }

  void _switchToPage(int page, {bool focusSearch = false}) {
    if (page == 0) {
      _discoverFocus.unfocus();
    }
    if (_activePage != page) {
      setState(() => _activePage = page);
    }
    if (_pageController.hasClients && _pageController.page?.round() != page) {
      unawaited(
        _pageController
            .animateToPage(
              page,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
          if (focusSearch && mounted && _activePage == 1) {
            _discoverFocus.requestFocus();
          }
        }),
      );
    } else if (focusSearch && page == 1) {
      _discoverFocus.requestFocus();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.pageRequest?.addListener(_handleExternalPageRequest);
    unawaited(_feedController.feedConfig.load());
    unawaited(_feedController.savedSearches.load());
    UpdateNotificationService.instance.setOnOpenUpdates(
      _openUpdatesFromNotification,
    );
    UpdateNotificationService.instance.setOnOpenExtensions(
      _openExtensionsFromNotification,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Bookmarks stream in from Firestore asynchronously -- the first
      // delivery may land after this callback. Watch for it.
      _armBookmarkListener();
      _armRecommendedListener();
      unawaited(_checkPendingOpenUpdates());
    });
    _deferredMaintenanceTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      _deferredMaintenanceReady = true;
      _runDeferredMaintenance();
    });
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageRequest != widget.pageRequest) {
      oldWidget.pageRequest?.removeListener(_handleExternalPageRequest);
      widget.pageRequest?.addListener(_handleExternalPageRequest);
    }
  }

  @override
  void dispose() {
    widget.pageRequest?.removeListener(_handleExternalPageRequest);
    UpdateNotificationService.instance.setOnOpenUpdates(null);
    UpdateNotificationService.instance.setOnOpenExtensions(null);
    WidgetsBinding.instance.removeObserver(this);
    _deferredMaintenanceTimer?.cancel();
    unawaited(_connectivitySub?.cancel());
    _pageController.dispose();
    _feedScrolledNotifier.dispose();
    _discoverFocus.dispose();
    _discoverOpenRequest.dispose();
    _feedController.dispose();
    if (_bookmarkProviderForRecommended != null &&
        _recommendedListener != null) {
      _bookmarkProviderForRecommended!
          .removeListener(_recommendedListener!);
    }
    if (_autoUpdateProvider != null && _autoUpdateListener != null) {
      _autoUpdateProvider!.removeListener(_autoUpdateListener!);
    }
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_connectivityBound) {
      _connectivityBound = true;
      try {
        final monitor = context.read<ConnectivityMonitor?>();
        _connectivitySub = monitor?.onOnline.listen((_) {
          if (!mounted) return;
          final catalog = context.read<CatalogProvider>();
          final shouldReloadHome = !catalog.loading &&
              (catalog.error != null ||
                  (catalog.homeTrending.isEmpty &&
                      catalog.extensionSources.isNotEmpty));
          if (shouldReloadHome) {
            unawaited(
              catalog.loadHome(
                bookmarks: context.read<BookmarkProvider>().all,
              ),
            );
          }
          if (_deferredMaintenanceReady) {
            unawaited(_checkUpdates());
          }
        });
      } catch (_) {}
    }
    if (_reloadScheduled) return;
    // One scheduled reload per dependency pass (including the first build).
    _reloadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted) return;
        final catalog = context.read<CatalogProvider>();
        // Cold start: the stored source preference may not have settled
        // yet. Resolve it before reading/comparing so non-default users
        // do not burn one discover request on the default source.
        await catalog.loadPrimarySource();
        if (!mounted) return;
        final sourceId = catalog.primarySourceId;
        if (_loadedSourceId == sourceId) return;
        _loadedSourceId = sourceId;
        await catalog.loadHome(
          bookmarks: context.read<BookmarkProvider>().all,
        );
      } finally {
        _reloadScheduled = false;
      }
    });
  }

  bool _appUpdateChecked = false;

  void _runDeferredMaintenance() {
    if (!mounted) return;
    if (!_appUpdateChecked) {
      _appUpdateChecked = true;
      unawaited(_checkAppUpdateInBackground());
    }
    final provider = context.read<BookmarkProvider>();
    if (provider.all.isEmpty) return;
    TrackerProvider? tracker;
    try {
      tracker = context.read<TrackerProvider?>();
    } catch (_) {}
    CatalogProvider? catalog;
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    unawaited(
      AutoBackupService.instance.runStartupBackupIfDue(
        provider,
        tracker: tracker,
        catalog: catalog,
      ),
    );
    if (!_autoCheckedUpdates && !_startupUpdateInFlight) {
      unawaited(_runStartupUpdateCheck());
    }
  }

  Future<void> _checkAppUpdateInBackground() async {
    final release = await AppUpdateService.instance.checkForUpdatesIfDue(
      currentVersion: AppVersionService.instance.version,
    );
    if (release == null || !mounted) return;
    await showAppUpdateDialog(
      context,
      release,
      dismissOnLater: true,
    );
  }

  bool _hasUnloadedMihonBookmark(
    List<Bookmark> bookmarks,
    CatalogProvider catalog,
  ) {
    for (final b in bookmarks) {
      if (b.sourceId.startsWith('mihon_') &&
          catalog.sourceFor(b.sourceId) == null) {
        return true;
      }
    }
    return false;
  }

  /// Coordinates cold-start update checks with background extension warmup so
  /// saved community-extension titles are registered before the sweep runs.
  Future<void> _runStartupUpdateCheck() async {
    if (_startupUpdateInFlight || _autoCheckedUpdates || !mounted) return;
    _startupUpdateInFlight = true;
    try {
      final bookmarks = context.read<BookmarkProvider>().all;
      if (bookmarks.isEmpty) return;
      final catalog = context.read<CatalogProvider>();
      final extService = MihonExtensionService.instance;
      if (_hasUnloadedMihonBookmark(bookmarks, catalog)) {
        if (!extService.isInitialized) {
          try {
            await extService.initialize();
          } catch (_) {}
        }
        await catalog.waitForExtensionSync();
        if (!mounted) return;
      }
      await _checkUpdates(isStartup: true);
      if (mounted && !_hasUnloadedMihonBookmark(bookmarks, catalog)) {
        _autoCheckedUpdates = true;
      }
    } finally {
      _startupUpdateInFlight = false;
    }
  }

  /// Fires the update check once, as soon as saved titles exist and the
  /// post-launch deferral window has elapsed.
  void _armBookmarkListener() {
    final provider = context.read<BookmarkProvider>();
    void listener() {
      if (!_deferredMaintenanceReady) return;
      if (provider.all.isEmpty) return;
      _runDeferredMaintenance();
    }

    _autoUpdateProvider = provider;
    _autoUpdateListener = listener;
    provider.addListener(listener);
  }

  void _armRecommendedListener() {
    final provider = context.read<BookmarkProvider>();
    _bookmarkProviderForRecommended = provider;
    void listener() => _onBookmarksChanged();
    _recommendedListener = listener;
    provider.addListener(listener);
    // If bookmarks already landed before we subscribed, heal immediately.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onBookmarksChanged());
  }

  void _onBookmarksChanged() {
    if (!mounted) return;
    if (_recommendedReloadPending) return;
    final bookmarks = context.read<BookmarkProvider>().all;
    if (bookmarks.isEmpty) return;
    final catalog = context.read<CatalogProvider>();
    if (catalog.homeRecommended.isNotEmpty) return;
    _recommendedReloadPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted) return;
        final freshBookmarks = context.read<BookmarkProvider>().all;
        if (freshBookmarks.isEmpty) return;
        final freshCatalog = context.read<CatalogProvider>();
        if (freshCatalog.homeRecommended.isNotEmpty) return;
        await freshCatalog.refreshRecommended(freshBookmarks);
      } finally {
        if (mounted) _recommendedReloadPending = false;
      }
    });
  }

  Future<void> _checkPendingOpenUpdates() async {
    final open =
        await UpdateNotificationService.instance.consumePendingOpenUpdates();
    if (open && mounted) {
      _openUpdatesFromNotification();
      return;
    }
    final openExtensions =
        await UpdateNotificationService.instance.consumePendingOpenExtensions();
    if (openExtensions && mounted) {
      _openExtensionsFromNotification();
    }
  }

  void _openUpdatesFromNotification() {
    if (!mounted) return;
    unawaited(UpdateNotificationService.instance.cancel());
    if (widget.onExplore != null) {
      widget.onExplore!(2);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const UpdatesScreen()),
    );
  }

  void _openExtensionsFromNotification() {
    if (!mounted) return;
    unawaited(UpdateNotificationService.instance.cancelExtensionUpdates());
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ExtensionsScreen(initialTab: 0),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _deferredMaintenanceReady) {
      unawaited(_checkUpdates());
    }
  }

  Future<void> _checkUpdates({
    bool force = false,
    bool isStartup = false,
  }) async {
    if (!mounted) return;
    final bookmarks = context.read<BookmarkProvider>();
    if (bookmarks.all.isEmpty) return;

    final updates = context.read<UpdatesProvider>();
    final catalog = context.read<CatalogProvider>();
    Duration? effectiveCooldown =
        force ? null : const Duration(minutes: 15);
    if (!force) {
      UpdateSettingsStore settings;
      try {
        settings = context.read<UpdateSettingsStore?>() ??
            UpdateSettingsStore.instance;
      } catch (_) {
        settings = UpdateSettingsStore.instance;
      }
      final pendingBgTrigger =
          await BackgroundUpdateScheduler.instance.consumePendingTrigger();
      await Future.wait([
        if (!settings.loaded) settings.load(),
        updates.reloadFromDisk(),
      ]);
      if (!mounted) return;
      if (pendingBgTrigger != null) {
        if (settings.interval == AutoUpdateInterval.never) {
          return;
        }
        effectiveCooldown = null;
      } else {
        if (!settings.shouldRunAutomaticUpdate(lastCheck: updates.lastCheck)) {
          return;
        }
        if (settings.interval == AutoUpdateInterval.onLaunch) {
          if (!isStartup || updates.hasRunLaunchCheck) {
            return;
          }
          effectiveCooldown = null;
        }
      }
    }

    await updates.refresh(
      bookmarks.all,
      sources: catalog.orderedSources,
      force: force,
      respectCategories: true,
      cooldown: effectiveCooldown,
    );
  }

  Future<void> _refresh() async {
    final catalog = context.read<CatalogProvider>();
    await Future.wait([
      catalog.loadHome(
        bookmarks: context.read<BookmarkProvider>().all,
      ),
      if (_feedController.feedConfig.items.isNotEmpty)
        _feedController.refresh(catalog.visibleOrderedSources, force: true),
    ]);
    _autoCheckedUpdates = true; // manual pull always re-checks
    await _checkUpdates(force: true);
  }

  void _openManageFeeds(CatalogProvider catalog) {
    unawaited(
      showManageFeedsSheet(
        context: context,
        feedConfig: _feedController.feedConfig,
        savedSearches: _feedController.savedSearches,
        sources: catalog.visibleOrderedSources,
        onChanged: () {
          unawaited(
            _feedController.refresh(catalog.visibleOrderedSources, force: true),
          );
        },
      ),
    );
  }

  void _openFeedRailInDiscover(FeedEntryConfig config) {
    final feed = switch (config.kind) {
      FeedKind.latest => SourceFeed.latest,
      FeedKind.popular => SourceFeed.trending,
      FeedKind.savedSearch => null,
    };
    _discoverOpenRequest.value = (
      sourceId: config.sourceId,
      feed: feed,
    );
    _switchToPage(1);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    _feedController.attachCatalog(catalog);
    final source = catalog.primarySource;
    final trending = catalog.homeTrending;
    final sources = catalog.visibleOrderedSources;
    final sourceById = {for (final s in sources) s.id: s};

    if (!_didLoadFeed) {
      _didLoadFeed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_feedController.refresh(sources));
        }
      });
    }

    BookmarkProvider? bookmarks;
    try {
      bookmarks = context.read<BookmarkProvider?>();
    } catch (_) {}

    final topInset = MediaQuery.paddingOf(context).top + _kHomeHeaderHeight;

    final feedPage = _KeepAlivePage(
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis == Axis.vertical) {
            final next = notification.metrics.pixels > 4.0;
            if (next != _feedScrolledNotifier.value) {
              _feedScrolledNotifier.value = next;
            }
          }
          return false;
        },
        child: RefreshIndicator(
          edgeOffset: topInset,
          color: context.komaColors.primary,
          backgroundColor: context.komaColors.surfaceHigh,
          onRefresh: _refresh,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              _feedController,
              _feedController.feedConfig,
            ]),
            builder: (context, _) {
              final customRails = _feedController.rails;
              final hasCustomFeeds = customRails.isNotEmpty;

              if (!hasCustomFeeds && catalog.loading && trending.isEmpty) {
                return _HomeSkeleton(topInset: topInset);
              }
              if (!hasCustomFeeds && catalog.error != null && trending.isEmpty) {
                return _ErrorPanel(
                  message: catalog.error!,
                  onRetry: _refresh,
                  topInset: topInset,
                );
              }

              return ListView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                padding: EdgeInsets.only(
                  top: topInset + 4,
                  bottom: MediaQuery.paddingOf(context).bottom +
                      kShellBottomClearance,
                ),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                  child: HomeSourceSwitcherPill(
                    pinnedFeedCount: customRails.length,
                    onManageFeeds: () => _openManageFeeds(catalog),
                    onSourceSelected: hasCustomFeeds
                        ? (sourceId) {
                            _discoverOpenRequest.value = (
                              sourceId: sourceId,
                              feed: SourceFeed.trending,
                            );
                            _switchToPage(1);
                          }
                        : null,
                  ),
                ),
                const _ContinueReadingRail(),
                if (hasCustomFeeds) ...[
                  const _UnfoldBannerSection(),
                  for (final rail in customRails)
                    FeedRailSection(
                      key: ValueKey('home-feed-rail-${rail.config.id}'),
                      rail: rail,
                      sourceName:
                          sourceById[rail.config.sourceId]?.name ??
                              rail.config.sourceId,
                      source: sourceById[rail.config.sourceId],
                      bookmarks: bookmarks,
                      onSeeAll: () => _openFeedRailInDiscover(rail.config),
                      onRetry: () => unawaited(
                        _feedController.retryFeed(rail.config.id, sources),
                      ),
                    ),
                  if (catalog.homeRecommended.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    SectionHeader(
                      title: 'Recommended Picks',
                      actionLabel: 'See all',
                      onAction: () => openCatalogSection(
                        context,
                        CatalogSection.recommended,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SourceEntryRail(
                      entries: catalog.homeRecommended,
                      staggered: true,
                      section: 'home-recommended',
                    ),
                  ],
                ] else ...[
                  if (catalog.extensionSources.isEmpty && trending.isEmpty) ...[
                    const StandaloneOnboardingCard(),
                    const SizedBox(height: 16),
                  ],
                  if (trending.isNotEmpty) ...[
                    _SourceHeroCarousel(
                      items: trending.take(5).toList(),
                      sourceName: source.name,
                    ),
                    const SizedBox(height: 28),
                  ],
                  const _UnfoldBannerSection(),
                  if (catalog.homeRecommended.isNotEmpty) ...[
                    SectionHeader(
                      title: 'Recommended Picks',
                      actionLabel: 'See all',
                      onAction: () => openCatalogSection(
                        context,
                        CatalogSection.recommended,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SourceEntryRail(
                      entries: catalog.homeRecommended,
                      staggered: true,
                      section: 'home-recommended',
                    ),
                    const SizedBox(height: 28),
                  ],
                  if (catalog.homeNewReleases.isNotEmpty) ...[
                    SectionHeader(
                      title: 'Latest Updates',
                      actionLabel: 'See all',
                      onAction: () => openCatalogSection(
                        context,
                        CatalogSection.newReleases,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SourceEntryRail(
                      entries: catalog.homeNewReleases,
                      staggered: true,
                      section: 'home-latest',
                    ),
                    const SizedBox(height: 28),
                  ],
                  if (trending.isNotEmpty) ...[
                    SectionHeader(
                      title: 'Trending',
                      actionLabel: 'See all',
                      onAction: () => openCatalogSection(
                        context,
                        CatalogSection.popularWeek,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SourceEntryRail(
                      entries: trending.length > 5
                          ? trending.sublist(5)
                          : trending,
                      staggered: true,
                      section: 'home-trending',
                    ),
                    const SizedBox(height: 28),
                  ],
                  if (catalog.homeRecentlyAdded.isNotEmpty) ...[
                    SectionHeader(
                      title: 'Recently Added',
                      actionLabel: 'See all',
                      onAction: () => openCatalogSection(
                        context,
                        CatalogSection.recentlyAdded,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SourceEntryRail(
                      entries: catalog.homeRecentlyAdded,
                      staggered: true,
                      section: 'home-recent',
                    ),
                  ],
                ],
              ],
            );
          },
        ),
      ),
      ),
    );

    final discoverPage = _KeepAlivePage(
      child: Padding(
        padding: EdgeInsets.only(top: topInset),
        child: SearchScreen(
          embedded: true,
          externalFocusNode: _discoverFocus,
          openRequest: _discoverOpenRequest,
        ),
      ),
    );

    return Stack(
      children: [
        Positioned.fill(
          child: PageView(
            controller: _pageController,
            physics: const BouncingScrollPhysics(),
            onPageChanged: (i) {
              if (i == 0) {
                _discoverFocus.unfocus();
              }
              if (_activePage != i) {
                setState(() => _activePage = i);
              }
            },
            children: [
              feedPage,
              discoverPage,
            ],
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<bool>(
            valueListenable: _feedScrolledNotifier,
            builder: (_, feedScrolled, child) => KomaFrostedTopBar(
              scrolled: _activePage == 0 && feedScrolled,
              child: child!,
            ),
            child: _Header(
              activePage: _activePage,
              pageController: _pageController,
              onSelectPage: (page) => _switchToPage(page),
            ),
          ),
        ),
      ],
    );
  }
}

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// The monthly recap banner.
///
/// It lives in its own widget because it is the only part of the home
/// screen that depends on the READ EVENTS. The home screen therefore does
/// not watch the bookmark provider at all, so a progress write (every few
/// seconds while reading) rebuilds only the continue rail and this banner
/// instead of the whole screen.
class _UnfoldBannerSection extends StatefulWidget {
  const _UnfoldBannerSection();

  @override
  State<_UnfoldBannerSection> createState() => _UnfoldBannerSectionState();
}

class _UnfoldBannerSectionState extends State<_UnfoldBannerSection> {
  bool _dismissed = false;

  /// Cached Unfold calculation so rebuilds during scroll or catalog updates
  /// never re-aggregate the 2000-event reading history synchronously.
  KomaUnfoldData? _cachedUnfoldData;
  int _lastReadEventCount = -1;
  DateTime? _lastReadEventTimestamp;
  int _lastBookmarkCount = -1;
  int _lastUnfoldMonth = -1;
  int _lastUnfoldYear = -1;

  @override
  Widget build(BuildContext context) {
    // Only rebuild when read-event count/latest timestamp or saved count
    // changes, rather than on every page-turn bookmark update.
    context.select<BookmarkProvider, (int, DateTime?, int)>(
      (b) => (
        b.readEvents?.entries.length ?? 0,
        b.readEvents?.entries.lastOrNull?.timestamp,
        b.all.length,
      ),
    );
    final bookmarks = context.read<BookmarkProvider>();
    final readEvents = bookmarks.readEvents?.entries ?? const [];
    final now = DateTime.now();
    final isDecember = now.month == 12;
    final period = isDecember
        ? UnfoldPeriod.yearly(year: now.year)
        : UnfoldPeriod.monthly(year: now.year, month: now.month);
    final periodEventsCount = readEvents.where((e) {
      final local = e.timestamp.toLocal();
      return isDecember
          ? local.year == now.year
          : (local.year == now.year && local.month == now.month);
    }).length;
    // Story Slides are yearly-only (featured in December); Jan-Nov month-ends
    // link straight into the Monthly Unfold Replay view.
    if (periodEventsCount < 3 || _dismissed || !_monthIsEnding(now)) {
      return const SizedBox.shrink();
    }

    final unfoldData = _unfoldData(bookmarks, readEvents, period, now);
    if (unfoldData == null) return const SizedBox.shrink();

    return Column(
      children: [
        UnfoldHomeBanner(
          period: period,
          data: unfoldData,
          // The Home tab keeps its state while another tab is visible; a
          // shader repainting behind the reader is frames spent on nothing.
          isPaused: !TickerMode.valuesOf(context).enabled,
          onWatch: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => isDecember
                  ? KomaUnfoldStoryScreen(data: unfoldData)
                  : KomaUnfoldArchiveScreen(
                      initialYear: now.year,
                      initialMonth: now.month,
                    ),
            ),
          ),
          onDismiss: () => setState(() => _dismissed = true),
        ),
        const SizedBox(height: 28),
      ],
    );
  }

  /// Whether [now] sits in the closing days of its month.
  ///
  /// A month in review only makes sense once the month is nearly over, so
  /// the banner waits for the last few days instead of showing a
  /// half-finished month.
  static bool _monthIsEnding(DateTime now) {
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    return now.day >= daysInMonth - 4;
  }

  /// The aggregation, recomputed only when its inputs actually changed.
  KomaUnfoldData? _unfoldData(    BookmarkProvider bookmarks,
    List<ReadEventEntry> readEvents,
    UnfoldPeriod period,
    DateTime now,
  ) {
    final latestTimestamp =
        readEvents.isNotEmpty ? readEvents.last.timestamp : null;
    final bookmarkCount =
        bookmarks.bookmarkCount + bookmarks.localEntriesForStats.length;
    if (_cachedUnfoldData != null &&
        _lastReadEventCount == readEvents.length &&
        _lastReadEventTimestamp == latestTimestamp &&
        _lastBookmarkCount == bookmarkCount &&
        _lastUnfoldMonth == now.month &&
        _lastUnfoldYear == now.year) {
      return _cachedUnfoldData;
    }
    final unfoldBookmarks = {
      for (final b in bookmarks.localEntriesForStats) b.key: b,
      ...bookmarks.items,
    };
    final data = buildKomaUnfold(
      period: period,
      events: readEvents,
      bookmarks: unfoldBookmarks,
      genresByBookmarkKey: resolveGenresForBookmarks(
        unfoldBookmarks,
        MangaMetadataService.instance,
      ),
    );
    _cachedUnfoldData = data;
    _lastReadEventCount = readEvents.length;
    _lastReadEventTimestamp = latestTimestamp;
    _lastBookmarkCount = bookmarkCount;
    _lastUnfoldMonth = now.month;
    _lastUnfoldYear = now.year;
    return data;
  }
}

/// Horizontal rail of saved titles with reading progress - one tap jumps
/// straight back into the exact chapter/page.
class _ContinueReadingRail extends StatelessWidget {
  const _ContinueReadingRail();

  @override
  Widget build(BuildContext context) {
    // The provider keeps the derived list's identity while its content is
    // unchanged, so this selector only rebuilds the rail when the
    // continue-reading entries really changed.
    final entries = context.select<BookmarkProvider, List<Bookmark>>(
      (bookmarks) => bookmarks.continueEntries,
    );
    final items = entries.take(10).toList();
    if (items.isEmpty) return const SizedBox(height: 8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        const SectionHeader(title: 'Continue Reading'),
        const SizedBox(height: 14),
        SizedBox(
          height: 226,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            scrollCacheExtent: const ScrollCacheExtent.pixels(400),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) {
              final bookmark = items[i];
              final tag = coverHeroTag(
                sourceId: bookmark.sourceId,
                key: bookmark.sourceKey,
                malId: bookmark.malId,
                section: 'home-continue',
              );
              return StaggerIn(
                index: i,
                child: _ResumeCard(
                  bookmark: bookmark,
                  heroTag: tag,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({required this.bookmark, this.heroTag});

  final Bookmark bookmark;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      // Land on the Title Details page -- the reader resolves chapters from
      // there. Source-backed bookmarks carry their SourceEntry so the
      // detail screen reads progress from the right source key.
      onTap: () {
        HapticFeedback.lightImpact();
        final entry = sourceEntryFromBookmark(bookmark);
        final tag = heroTag ??
            coverHeroTag(
              sourceId: bookmark.sourceId,
              key: bookmark.sourceKey,
              malId: bookmark.malId,
              section: 'home-continue',
            );
        Navigator.of(context).pushNamed(
          '/detail',
          arguments: DetailArgs(
            entry: entry,
            manga: entry == null
                ? Manga(
                    id: bookmark.malId,
                    title: bookmark.title,
                    coverUrl: bookmark.coverUrl,
                  )
                : null,
            heroTag: tag,
          ),
        );
      },
      child: SizedBox(
        width: 122,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CoverHero(
                  tag: heroTag ??
                      coverHeroTag(
                        sourceId: bookmark.sourceId,
                        key: bookmark.sourceKey,
                        malId: bookmark.malId,
                        section: 'home-continue',
                      ),
                  borderRadius: 16,
                  child: CoverImage(
                    url: bookmark.coverUrl,
                    width: 122,
                    height: 172,
                    borderRadius: 16,
                  ),
                ),
                // Darken the lower part so the progress chip pops.
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.55, 1],
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.65),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Text(
                    bookmark.progressLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.badge.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              bookmark.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.komaText.bodySmallStrong.copyWith(height: 1.2),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    this.activePage = 0,
    this.pageController,
    this.onSelectPage,
  });

  final int activePage;
  final PageController? pageController;
  final ValueChanged<int>? onSelectPage;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _HomeScreenState._kHomeHeaderHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const KomaMark(height: 26),
            const Spacer(),
            _HomeModeToggle(
              activePage: activePage,
              pageController: pageController,
              onSelectPage: onSelectPage,
            ),
          ],
        ),
      ),
    );
  }
}

/// Segmented `Feed | Discover` toggle with a sliding active capsule that
/// tracks [pageController] 1:1 during horizontal swipes and glides smoothly on
/// tap, honoring [MediaQuery.disableAnimationsOf].
class _HomeModeToggle extends StatelessWidget {
  const _HomeModeToggle({
    required this.activePage,
    this.pageController,
    this.onSelectPage,
  });

  final int activePage;
  final PageController? pageController;
  final ValueChanged<int>? onSelectPage;

  static const double _segmentWidth = 78.0;
  static const double _toggleHeight = 34.0;
  static const double _inset = 3.0;
  static const double _borderWidth = 1.0;

  double _liveProgress() {
    final controller = pageController;
    if (controller != null &&
        controller.hasClients &&
        controller.position.haveDimensions) {
      final raw = controller.page ?? activePage.toDouble();
      return raw.clamp(0.0, 1.0);
    }
    return activePage.clamp(0, 1).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final inner = _buildTrack(context, colors, disableAnimations);

    return Container(
      height: _toggleHeight,
      width: _segmentWidth * 2 + _inset * 2 + _borderWidth * 2,
      padding: const EdgeInsets.all(_inset),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(_toggleHeight / 2),
        border: Border.all(
          width: _borderWidth,
          color: context.komaHairline(
            Colors.white.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: inner,
    );
  }

  Widget _buildTrack(
    BuildContext context,
    KomaColors colors,
    bool disableAnimations,
  ) {
    final controller = pageController;
    if (controller != null && !disableAnimations) {
      return ListenableBuilder(
        listenable: controller,
        builder: (context, _) => _buildStack(context, colors, _liveProgress()),
      );
    }

    if (disableAnimations) {
      return _buildStack(context, colors, activePage.clamp(0, 1).toDouble());
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: activePage.clamp(0, 1).toDouble()),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => _buildStack(context, colors, t),
    );
  }

  Widget _buildStack(BuildContext context, KomaColors colors, double t) {
    final feedColor = Color.lerp(colors.onPrimary, colors.textMuted, t)!;
    final discoverColor = Color.lerp(colors.textMuted, colors.onPrimary, t)!;
    final innerRadius = (_toggleHeight - _inset * 2 - _borderWidth * 2) / 2;

    return LayoutBuilder(
      builder: (context, constraints) {
        final segWidth = constraints.maxWidth / 2;
        return Stack(
          children: [
            Positioned(
              left: t * segWidth,
              top: 0,
              bottom: 0,
              width: segWidth,
              child: DecoratedBox(
                key: const ValueKey('home_mode_active_pill'),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(innerRadius),
                ),
              ),
            ),
            Row(
              children: [
                _segment(
                  context,
                  key: const ValueKey('home_mode_feed'),
                  label: 'Feed',
                  color: feedColor,
                  selected: t <= 0.5,
                  radius: innerRadius,
                  onTap: () => onSelectPage?.call(0),
                ),
                _segment(
                  context,
                  key: const ValueKey('home_mode_discover'),
                  label: 'Discover',
                  color: discoverColor,
                  selected: t > 0.5,
                  radius: innerRadius,
                  onTap: () => onSelectPage?.call(1),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _segment(
    BuildContext context, {
    required Key key,
    required String label,
    required Color color,
    required bool selected,
    required double radius,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              style: context.komaText.label.copyWith(
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Auto-advancing source-native hero banner with a Ken-Burns drift.
class _SourceHeroCarousel extends StatefulWidget {
  const _SourceHeroCarousel({required this.items, required this.sourceName});

  final List<SourceEntry> items;
  final String sourceName;

  @override
  State<_SourceHeroCarousel> createState() => _SourceHeroCarouselState();
}

class _SourceHeroCarouselState extends State<_SourceHeroCarousel> {
  late final PageController _page = PageController(viewportFraction: 0.84);
  Timer? _auto;

  /// Mirrors the surrounding [TickerMode]; an offstage Home tab must not keep
  /// advancing this carousel, because a page animation schedules frames.
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickerEnabled) return;
    _tickerEnabled = enabled;
    if (enabled) {
      _startTimer();
    } else {
      _pauseTimer();
    }
  }

  void _startTimer() {
    _auto?.cancel();
    if (!_tickerEnabled) return;
    if (widget.items.length <= 1) return;
    _auto = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!_page.hasClients) return;
      final next = (_page.page!.round() + 1) % widget.items.length;
      _page.animateToPage(
        next,
        duration: const Duration(milliseconds: 650),
        curve: Curves.fastOutSlowIn,
      );
    });
  }

  void _pauseTimer() {
    _auto?.cancel();
  }

  @override
  void dispose() {
    _auto?.cancel();
    _page.dispose();
    super.dispose();
  }

  void _openDetail(SourceEntry entry) {
    HapticFeedback.lightImpact();
    Navigator.of(context).pushNamed('/detail', arguments: entry);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;

    return Column(
      children: [
        SizedBox(
          height: 400,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification) {
                if (notification.dragDetails != null) {
                  _pauseTimer();
                }
              } else if (notification is ScrollEndNotification) {
                _startTimer();
              }
              return false;
            },
            child: PageView.builder(
              controller: _page,
              allowImplicitScrolling: true,
              itemCount: items.length,
              itemBuilder: (context, i) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: _SourceHeroSlide(
                    key: ValueKey('${items[i].sourceId}:${items[i].key}'),
                    entry: items[i],
                    sourceName: widget.sourceName,
                    onTap: () => _openDetail(items[i]),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 14),
        _CarouselDots(controller: _page, count: items.length),
      ],
    );
  }
}

class _CarouselDots extends StatelessWidget {
  const _CarouselDots({
    required this.controller,
    required this.count,
  });

  final PageController controller;
  final int count;

  @override
  Widget build(BuildContext context) {
    final primary = context.komaColors.primary;
    final inactive = context.komaColors.textMuted.withValues(alpha: 0.30);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final page = controller.hasClients
              ? (controller.page ?? controller.initialPage.toDouble())
              : controller.initialPage.toDouble();
          return SizedBox(
            height: 8,
            child: CustomPaint(
              size: const Size(double.infinity, 8),
              painter: _CarouselDotsPainter(
                page: page,
                count: count,
                primaryColor: primary,
                inactiveColor: inactive,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CarouselDotsPainter extends CustomPainter {
  const _CarouselDotsPainter({
    required this.page,
    required this.count,
    required this.primaryColor,
    required this.inactiveColor,
  });

  final double page;
  final int count;
  final Color primaryColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (count <= 0) return;
    const baseWidth = 6.0;
    const expandedWidth = 22.0;
    const dotHeight = 6.0;
    const gap = 6.0;

    final totalWidth = (count - 1) * baseWidth + expandedWidth + (count - 1) * gap;
    double startX = (size.width - totalWidth) / 2.0;
    final startY = (size.height - dotHeight) / 2.0;

    final paint = Paint()..isAntiAlias = true;

    for (int i = 0; i < count; i++) {
      final dist = (page - i).abs();
      final factor = (1.0 - dist).clamp(0.0, 1.0);
      final w = baseWidth + 16.0 * factor;
      final color = Color.lerp(inactiveColor, primaryColor, factor)!;

      paint.color = color;
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(startX, startY, w, dotHeight),
        const Radius.circular(4),
      );
      canvas.drawRRect(rrect, paint);
      startX += w + gap;
    }
  }

  @override
  bool shouldRepaint(_CarouselDotsPainter oldDelegate) {
    return oldDelegate.page != page ||
        oldDelegate.count != count ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.inactiveColor != inactiveColor;
  }
}

class _SourceHeroSlide extends StatelessWidget {
  const _SourceHeroSlide({
    super.key,
    required this.entry,
    required this.sourceName,
    required this.onTap,
  });

  final SourceEntry entry;
  final String sourceName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = entry.status?.trim();
    final genres = entry.genres
        .where((genre) => genre.trim().isNotEmpty)
        .take(3)
        .toList();

    return RepaintBoundary(
      child: PressableScale(
        pressedScale: 0.98,
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CoverImage(
                url: entry.coverUrl,
                borderRadius: 0,
                width: double.infinity,
                height: double.infinity,
              ),
            RepaintBoundary(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.40, 0.70, 1.0],
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.20),
                          Colors.black.withValues(alpha: 0.75),
                          Colors.black.withValues(alpha: 0.95),
                        ],
                      ),
                    ),
                  ),
                  Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (genres.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final genre in genres) _Pill(genre),
                      ],
                    ),
                  if (genres.isNotEmpty) const SizedBox(height: 12),
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KomaText.display.copyWith(color: Colors.white),
                  ),
                  if (status != null && status.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KomaText.bodySmallStrong.copyWith(
                        color: Colors.white,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.60),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Text(
        text,
        style: KomaText.label.copyWith(
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// Horizontal source-entry carousel with staggered entrances.
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton({this.topInset = 0});

  final double topInset;

  /// One live-layout block: section-header line pair over a shimmer rail
  /// of covers sized like SourceEntryCard (132 wide, 1.45 ratio).
  Widget _section() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            SkeletonLine(width: 130, height: 16),
            Spacer(),
            SkeletonLine(width: 48, height: 13),
          ],
        ),
        const SizedBox(height: 16),
        _rail(),
      ],
    );
  }

  static Widget _rail() {
    return SizedBox(
      height: 236,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, _) => const SizedBox(
          width: 128,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonCover(width: 128, height: 186, borderRadius: 16),
              SizedBox(height: 8),
              SkeletonLine(width: 108, height: 11),
              SizedBox(height: 6),
              SkeletonLine(width: 72, height: 11),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(20, topInset + 8, 20, 0),
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: SkeletonBox(width: 176, height: 38, borderRadius: 20),
        ),
        const SizedBox(height: 18),
        // Hero card, matching the live carousel's rounded banner.
        const SkeletonCover(height: 380, borderRadius: 28),
        const SizedBox(height: 28),
        _section(),
        const SizedBox(height: 24),
        _section(),
      ],
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    required this.message,
    required this.onRetry,
    this.topInset = 0,
  });

  final String message;
  final VoidCallback onRetry;
  final double topInset;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: EdgeInsets.only(
        top: topInset + 4,
        bottom: MediaQuery.paddingOf(context).bottom + kShellBottomClearance,
      ),
      children: [
        // Keep the source switcher accessible even when the active source fails to load.
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 14),
          child: Align(
            alignment: Alignment.centerLeft,
            child: HomeSourceSwitcherPill(),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.sizeOf(context).height * 0.54,
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (KomaExpressions.enabled(context)) ...[
                    Image.asset(
                      'assets/stickers/disconnected.webp',
                      width: 130,
                      height: 130,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 18),
                  ],
                  const Text(
                    'Could not load the shelf',
                    style: KomaText.title,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message.replaceFirst('Exception: ', ''),
                    textAlign: TextAlign.center,
                    style: context.komaText.bodySmall,
                  ),
                  const SizedBox(height: 22),
                  GlowButton(
                    label: 'Try again',
                    icon: Icons.refresh_rounded,
                    // Compact pill to match the library empty state.
                    expanded: false,
                    onPressed: onRetry,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
