import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/catalog_provider.dart';
import '../providers/tracker_provider.dart';
import '../providers/updates_provider.dart';
import '../services/background_update_scheduler.dart';
import '../services/chapter_source.dart';
import '../services/deep_link_service.dart';
import '../services/download_service.dart';
import '../services/metadata/manga_metadata_service.dart';
import '../services/mihon/mihon_extension_service.dart';
import '../services/update_notification_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../widgets/koma_motion_widgets.dart';
import '../widgets/koma_nav_icon.dart';
import '../widgets/pill_nav_bar.dart';
import 'library/library_screen.dart';
import 'home/home_screen.dart';
import 'profile/profile_screen.dart';
import 'updates/updates_screen.dart';

/// Main navigation shell: Home, Library, Updates, and Profile tabs kept alive
/// in an [IndexedStack], with a custom animated pill navigation bar.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell>
    with RestorationMixin, WidgetsBindingObserver {
  /// Survives process death / "Don't keep activities": the reader returns
  /// to the tab they were on instead of being dumped back on Home.
  late final RestorableInt _index = RestorableInt(0);
  Widget? _librarySelectionBar;

  /// Tabs that have been visited at least once. Unvisited tabs stay unmounted
  /// on cold boot so Home owns Frame 0 without paying the widget/prefs cost of
  /// Library, Updates, and Profile up front; once visited, each tab stays alive.
  final Set<int> _mountedTabs = {0};
  final List<Widget?> _builtTabs = List<Widget?>.filled(4, null);
  Timer? _postHomeTimer;
  final ValueNotifier<int> _homePageSignal = ValueNotifier<int>(0);

  @override
  String get restorationId => 'home_shell';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_index, 'shell_tab');
    _mountedTabs.add(_index.value);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BackgroundUpdateScheduler.instance.removeOnBackgroundTick(_onBackgroundTick);
    _postHomeTimer?.cancel();
    _homePageSignal.dispose();
    _index.dispose();
    super.dispose();
  }

  void _onBackgroundTick() {
    if (!mounted) return;
    unawaited(context.read<UpdatesProvider?>()?.reloadFromDisk());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncHeadlessBackgroundUpdates());
      unawaited(_drainPendingNotificationActions());
    }
  }

  Future<void> _syncHeadlessBackgroundUpdates() async {
    final triggered = await BackgroundUpdateScheduler.instance
        .consumePendingTrigger();
    if (triggered == null || !mounted) return;
    await context.read<UpdatesProvider?>()?.reloadFromDisk();
  }

  Future<void> _drainPendingNotificationActions() async {
    final pending = await UpdateNotificationService.instance
        .consumePendingNotificationActions();
    if (!mounted) return;
    if (pending.markRead.isEmpty && pending.download.isEmpty) return;

    UpdatesProvider? updates;
    CatalogProvider? catalog;
    DownloadService? downloads;
    try {
      updates = context.read<UpdatesProvider?>();
    } catch (_) {}
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    try {
      downloads = context.read<DownloadService?>();
    } catch (_) {}

    if (updates != null && pending.markRead.isNotEmpty) {
      for (final key in pending.markRead) {
        await updates.markReadByKey(key);
      }
    }
    if (updates != null &&
        catalog != null &&
        downloads != null &&
        pending.download.isNotEmpty) {
      for (final key in pending.download) {
        final update = updates.updateFor(key);
        if (update == null ||
            update.sourceId.isEmpty ||
            update.sourceKey.isEmpty ||
            update.chapters.isEmpty) {
          continue;
        }
        final source = catalog.sourceFor(update.sourceId);
        if (source == null) continue;
        final entry = SourceEntry(
          sourceId: update.sourceId,
          key: update.sourceKey,
          title: update.title,
          coverUrl: update.coverUrl,
        );
        final chapters = [
          for (final ch in update.chapters)
            if (!downloads.store.isDownloaded(key, ch.chapterId))
              ch.toChapter(),
        ];
        if (chapters.isNotEmpty) {
          unawaited(downloads.enqueue(key, source, entry, chapters));
        }
      }
    }
  }

  /// Stable callbacks.
  ///
  /// A tear-off is a NEW object on every reference, so passing `_select`
  /// inline would hand the tabs a different widget instance on every
  /// build - and a changed widget instance rebuilds the tab's whole
  /// subtree. Creating them once (here) keeps the identity stable.
  void _handleSelectionBar(Widget? bar) {
    setState(() => _librarySelectionBar = bar);
  }

  /// Lazily creates each tab once on first visit and reuses the exact same
  /// widget instance thereafter so Flutter short-circuits offstage rebuilds
  /// while preserving tab state across switches.
  void _openDiscoverOnHome() {
    _homePageSignal.value = 1;
    _select(0);
  }

  Widget _tabAt(int index) {
    return _builtTabs[index] ??= switch (index) {
      0 => HomeScreen(
          onExplore: _select,
          pageRequest: _homePageSignal,
        ),
      1 => LibraryScreen(
          onExplore: (_) => _openDiscoverOnHome(),
          onSelectionBarChanged: _handleSelectionBar,
        ),
      2 => const UpdatesScreen(embedded: true),
      _ => const ProfileScreen(embedded: true),
    };
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BackgroundUpdateScheduler.instance.addOnBackgroundTick(_onBackgroundTick);
    // Drain a `tachiyomi://add-repo` link only after the first frame, so the
    // root navigator exists and can host the confirmation dialog. init() is
    // idempotent, so a rebuilt shell never re-opens a handled link.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(DeepLinkService.instance.init());
    });
    // Stagger non-critical background warmups (metadata disk cache + AniList
    // startup pull) by 800ms so cached Home covers and initial feed revalidation
    // own the first second uncontested.
    _postHomeTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      unawaited(MangaMetadataService.instance.preload());
      unawaited(_syncHeadlessBackgroundUpdates());
      unawaited(_drainPendingNotificationActions());
      context.read<TrackerProvider>().maybeSyncOnStartup();
    });
  }

  void _select(int index) {
    if (index == 2) {
      unawaited(UpdateNotificationService.instance.cancel());
      unawaited(context.read<UpdatesProvider?>()?.markTabVisited());
    }
    if (index == _index.value) return;
    HapticFeedback.selectionClick();
    setState(() {
      _mountedTabs.add(index);
      _index.value = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final size = MediaQuery.sizeOf(context);
    // True tablet breakpoint matching Material 3 sw600dp while leaving
    // Flutter's default 800x600 test viewport on the phone PillNavBar layout.
    final useRail =
        size.width >= 600 && size.shortestSide >= 600 && size.longestSide >= 840;
    final stack = IndexedStack(
      index: _index.value,
      children: [
        // An IndexedStack keeps every mounted tab ALIVE, animations included.
        // Unvisited tabs stay as SizedBox.shrink() until first tap, and a
        // TickerMode + RepaintBoundary per slot mutes offstage tabs and
        // isolates each tab's GPU layer for zero-jank switches.
        for (var i = 0; i < _builtTabs.length; i++)
          TickerMode(
            key: ValueKey('shell-tab-ticker-$i'),
            enabled: i == _index.value,
            child: RepaintBoundary(
              child: _mountedTabs.contains(i)
                  ? _tabAt(i)
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );

    if (useRail) {
      int railUnreadUpdates = 0;
      try {
        railUnreadUpdates = context.select<UpdatesProvider?, int>(
          (u) => u?.unseenBadgeCount ?? 0,
        );
      } catch (_) {}

      Widget buildRailUpdatesIcon(bool selected) {
        final icon = KomaNavIcon(
          kind: KomaNavIconKind.updates,
          selected: selected,
          color: selected ? colors.primary : colors.textMuted,
          knockoutColor: colors.surface,
        );
        if (railUnreadUpdates <= 0) return icon;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            icon,
            Positioned(
              right: -6,
              top: -3,
              child: Container(
                key: const Key('rail_updates_badge'),
                constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.surface, width: 1.5),
                ),
                alignment: Alignment.center,
                child: Text(
                  railUnreadUpdates > 99 ? '99+' : '$railUnreadUpdates',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: colors.onPrimary,
                  ),
                ),
              ),
            ),
          ],
        );
      }

      Widget buildRailProfileIcon(bool selected) {
        return ListenableBuilder(
          listenable: MihonExtensionService.instance,
          builder: (context, _) {
            final hasUpdates =
                MihonExtensionService.instance.pendingUpdateCount > 0;
            final icon = KomaNavIcon(
              kind: KomaNavIconKind.profile,
              selected: selected,
              color: selected ? colors.primary : colors.textMuted,
              knockoutColor: colors.surface,
            );
            if (!hasUpdates) return icon;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                icon,
                Positioned(
                  right: -3,
                  top: -2,
                  child: Container(
                    key: const Key('rail_profile_update_dot'),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.surface, width: 1.2),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      }

      return Scaffold(
        backgroundColor: colors.background,
        body: Row(
          children: [
            SafeArea(
              right: false,
              bottom: false,
              child: NavigationRail(
                key: const ValueKey('shell_navigation_rail'),
                backgroundColor: colors.surface,
                selectedIndex: _index.value,
                onDestinationSelected: _select,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  NavigationRailDestination(
                    icon: KomaNavIcon(
                      kind: KomaNavIconKind.home,
                      selected: false,
                      color: colors.textMuted,
                      knockoutColor: colors.surface,
                    ),
                    selectedIcon: KomaNavIcon(
                      kind: KomaNavIconKind.home,
                      selected: true,
                      color: colors.primary,
                      knockoutColor: colors.surface,
                    ),
                    label: const Text('Home'),
                  ),
                  NavigationRailDestination(
                    icon: KomaNavIcon(
                      kind: KomaNavIconKind.library,
                      selected: false,
                      color: colors.textMuted,
                      knockoutColor: colors.surface,
                    ),
                    selectedIcon: KomaNavIcon(
                      kind: KomaNavIconKind.library,
                      selected: true,
                      color: colors.primary,
                      knockoutColor: colors.surface,
                    ),
                    label: const Text('Library'),
                  ),
                  NavigationRailDestination(
                    icon: buildRailUpdatesIcon(false),
                    selectedIcon: buildRailUpdatesIcon(true),
                    label: const Text('Updates'),
                  ),
                  NavigationRailDestination(
                    icon: buildRailProfileIcon(false),
                    selectedIcon: buildRailProfileIcon(true),
                    label: const Text('Profile'),
                  ),
                ],
              ),
            ),
            VerticalDivider(
              width: 1,
              color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
            ),
            Expanded(child: stack),
          ],
        ),
        bottomNavigationBar: (_index.value == 1 && _librarySelectionBar != null)
            ? KeyedSubtree(
                key: const ValueKey('library_bottom_selection_bar'),
                child: _librarySelectionBar!,
              )
            : null,
      );
    }

    return Scaffold(
      backgroundColor: colors.background,
      extendBody: true,
      body: stack,
      bottomNavigationBar: KomaSharedAxisSwitcher(
        axis: KomaSharedAxisType.vertical,
        duration: KomaDurations.medium1,
        layoutBuilder: (currentChild, previousChildren) {
          return Stack(
            alignment: Alignment.bottomCenter,
            children: <Widget>[
              ...previousChildren,
              ?currentChild,
            ],
          );
        },
        child: (_index.value == 1 && _librarySelectionBar != null)
            ? KeyedSubtree(
                key: const ValueKey('library_bottom_selection_bar'),
                child: _librarySelectionBar!,
              )
            : KeyedSubtree(
                key: const ValueKey('shell_pill_nav_bar'),
                child: PillNavBar(index: _index.value, onSelect: _select),
              ),
      ),
    );
  }
}
