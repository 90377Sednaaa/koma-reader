import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/bookmark_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/app_version_service.dart';
import '../../services/download_service.dart';
import '../../services/koma_image_caches.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/tracker_service_id.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_vector_logo.dart';
import '../../widgets/shell_metrics.dart';
import '../../widgets/tracker_badge.dart' show TrackerLogo;
import '../extensions/extensions_screen.dart';
import '../history/reading_history_screen.dart';
import '../integrations/integrations_screen.dart';
import '../migration/migration_hub_screen.dart';
import '../stats/stats_screen.dart';
import '../unfold/unfold_ambient_glow.dart';
import '../unfold/unfold_archive_screen.dart';
import '../unfold/unfold_visuals.dart';
import 'about_screen.dart';
import 'categories_screen.dart';
import 'data_storage_screen.dart';
import 'download_queue_screen.dart';
import 'profile_list_widgets.dart';
import 'settings_screen.dart';

/// Release label shown in Profile > About Koma and the About dialog. Dynamically
/// resolved from pubspec.yaml via [AppVersionService].
String get kKomaVersion => AppVersionService.instance.displayVersion;

/// Compact local profile hub: identity & library counts, Koma Unfold, daily
/// toggles/tools, and 1-tap access to [SettingsScreen] and [DataStorageScreen].
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, this.embedded = false});

  /// When true the screen lives inside the bottom-nav shell and shows no
  /// back button.
  final bool embedded;

  String _extensionsSummary() {
    final service = MihonExtensionService.instance;
    final installed = service.installed;
    if (installed.isEmpty) return 'Browse community sources';
    final pendingCount = service.pendingUpdateCount;
    if (pendingCount > 0) {
      return '${installed.length} installed • $pendingCount update${pendingCount == 1 ? '' : 's'} available';
    }
    return '${installed.length} installed';
  }

  String _downloadQueueSummary(DownloadService downloads) {
    final count = downloads.totalPendingCount;
    if (count == 0) return 'No active downloads';
    if (downloads.isPaused) {
      return 'Queue paused ($count chapter${count == 1 ? '' : 's'})';
    }
    final current = downloads.currentItem;
    if (current != null) {
      final others = count - 1;
      return 'Downloading "${current.mangaTitle}" ${current.chapterLabel}${others > 0 ? ' (+$others queued)' : ''}';
    }
    return '$count chapter${count == 1 ? '' : 's'} queued';
  }

  Widget _downloadQueueBadge(
    BuildContext context, {
    required int count,
    required bool isPaused,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isPaused
            ? const Color(0xFFFFB74D).withValues(alpha: 0.15)
            : context.komaColors.primary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        isPaused ? 'Paused' : '$count',
        style: context.komaText.meta.copyWith(
          fontWeight: FontWeight.w700,
          color: isPaused
              ? const Color(0xFFFFB74D)
              : context.komaColors.primary,
        ),
      ),
    );
  }

  String _dataStorageSummary(DownloadService? downloads) {
    if (downloads == null) return 'Backup & local manga';
    final store = downloads.store;
    final chapters = store.totalChapterCount;
    if (chapters == 0) return 'Backup, downloads & local manga';
    return '$chapters downloaded (${formatStorageBytes(store.totalBytes)}) • Backup';
  }

  @override
  Widget build(BuildContext context) {
    final savedCount = context.select<BookmarkProvider, int>(
      (b) => b.bookmarkCount,
    );
    final inProgressCount = context.select<BookmarkProvider, int>(
      (b) => b.inProgress.length,
    );
    final categoryCount = context.select<BookmarkProvider, int>(
      (b) => b.categoryNames.length,
    );
    final trackerSummary = context.select<
        TrackerProvider?,
        ({
          int count,
          TrackerServiceId? activeService,
          String? serviceName,
          String? username,
          String avatarUrl,
        })>(
      (tracker) {
        if (tracker == null) {
          return (
            count: 0,
            activeService: null,
            serviceName: null,
            username: null,
            avatarUrl: '',
          );
        }
        final connected = tracker.connectedTrackers;
        if (connected.isEmpty) {
          return (
            count: 0,
            activeService: null,
            serviceName: null,
            username: null,
            avatarUrl: '',
          );
        }
        final active = tracker.effectiveProfileTracker;
        if (active == null) {
          return (
            count: connected.length,
            activeService: null,
            serviceName: null,
            username: null,
            avatarUrl: '',
          );
        }
        final account = tracker.accountFor(active);
        final name = account?.username.trim() ?? '';
        return (
          count: connected.length,
          activeService: active,
          serviceName: active.displayName,
          username: name.isNotEmpty ? name : null,
          avatarUrl: account?.avatarUrl.trim() ?? '',
        );
      },
    );
    final headerTitle = trackerSummary.username;
    final headerSubtitle = switch (trackerSummary.count) {
      0 => 'Local library',
      1 when trackerSummary.activeService == null =>
        'Local library • 1 tracker',
      1 => 'Connected to ${trackerSummary.serviceName}',
      final count when trackerSummary.activeService == null =>
        'Local library • $count trackers',
      final count =>
        '${trackerSummary.serviceName} • $count trackers connected',
    };
    final activeAvatarUrl = trackerSummary.avatarUrl;
    final hasDownloads = context.select<DownloadService?, bool>(
      (d) => d != null,
    );

    return Scaffold(
      backgroundColor: context.komaColors.background,
      body: KomaFrostedPageLayout(
        topBarHeight: embedded ? 0.0 : kKomaAppTopBarHeight,
        topBar: embedded
            ? const SizedBox.shrink()
            : const AppTopBar(title: 'Profile', plainBack: true),
        bodyBuilder: (context, topInset) => SingleChildScrollView(
          clipBehavior: Clip.none,
          physics: const BouncingScrollPhysics(),
          // Bottom clears the floating nav pill: with extendBody the shell
          // inflates MediaQuery's bottom inset to the bar's full height.
          padding: EdgeInsets.fromLTRB(
            20,
            embedded ? topInset + 32 : topInset + 6,
            20,
            MediaQuery.paddingOf(context).bottom + kShellBottomClearance,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProfileBanner(
              avatarUrl: activeAvatarUrl,
              title: headerTitle,
              subtitle: headerSubtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const IntegrationsScreen(),
                ),
              ),
            ),
            if (trackerSummary.count >= 1) ...[
              const SizedBox(height: 6),
              Center(
                child: _ProfileIdentitySwitcherPill(
                  activeService: trackerSummary.activeService,
                  onTap: () => _showProfileDisplaySheet(context),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    icon: Icons.bookmark_rounded,
                    value: '$savedCount',
                    label: 'Saved',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _StatTile(
                    icon: Icons.local_fire_department_rounded,
                    value: '$inProgressCount',
                    label: 'In progress',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const _KomaUnfoldProfileCard(),
            const SizedBox(height: 14),
            // Quick daily toggle
            ProfileListCard(
              children: [
                ListenableBuilder(
                  listenable: MihonExtensionService.instance,
                  builder: (context, _) {
                    final incognito =
                        MihonExtensionService.instance.globalIncognito;
                    return ProfileListTile(
                      dense: true,
                      icon: Icons.visibility_off_rounded,
                      title: 'Incognito mode',
                      subtitle: incognito
                          ? 'Pauses reading history and chapter progress'
                          : 'Pauses reading history',
                      trailing: Switch.adaptive(
                        value: incognito,
                        onChanged: (v) => MihonExtensionService.instance
                            .setGlobalIncognito(v),
                      ),
                      onTap: () => MihonExtensionService.instance
                          .setGlobalIncognito(!incognito),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Daily tools
            ProfileListCard(
              children: [
                ListenableBuilder(
                  listenable: MihonExtensionService.instance,
                  builder: (context, _) {
                    final pendingCount =
                        MihonExtensionService.instance.pendingUpdateCount;
                    return ProfileListTile(
                      dense: true,
                      icon: Icons.extension_rounded,
                      title: 'Extensions',
                      subtitle: _extensionsSummary(),
                      trailing: pendingCount > 0
                          ? Container(
                              key: const Key('profile_extensions_update_badge'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: context.komaColors.primary
                                    .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '$pendingCount',
                                style: context.komaText.meta.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: context.komaColors.primary,
                                ),
                              ),
                            )
                          : null,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ExtensionsScreen(),
                        ),
                      ),
                    );
                  },
                ),
                if (hasDownloads) ...[
                  const ProfileListDivider(),
                  Builder(
                    builder: (context) {
                      final queueSlice = context.select<
                          DownloadService?,
                          ({String summary, int count, bool paused})>((d) {
                        if (d == null) {
                          return (
                            summary: 'No active downloads',
                            count: 0,
                            paused: false,
                          );
                        }
                        return (
                          summary: _downloadQueueSummary(d),
                          count: d.totalPendingCount,
                          paused: d.isPaused,
                        );
                      });
                      final trailing = queueSlice.count == 0
                          ? null
                          : _downloadQueueBadge(
                              context,
                              count: queueSlice.count,
                              isPaused: queueSlice.paused,
                            );
                      return ProfileListTile(
                        dense: true,
                        icon: Icons.downloading_rounded,
                        title: 'Download queue',
                        subtitle: queueSlice.summary,
                        trailing: trailing,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const DownloadQueueScreen(),
                          ),
                        ),
                      );
                    },
                  ),
                ],
                const ProfileListDivider(),
                ProfileListTile(
                  dense: true,
                  icon: Icons.swap_horiz_rounded,
                  title: 'Migrate library',
                  subtitle: 'Move titles between sources',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const MigrationHubScreen(),
                    ),
                  ),
                ),
                const ProfileListDivider(),
                ProfileListTile(
                  dense: true,
                  icon: Icons.label_outline_rounded,
                  title: 'Categories',
                  subtitle: categoryCount == 0
                      ? 'Organize your library'
                      : '$categoryCount ${categoryCount == 1 ? 'category' : 'categories'}',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const CategoriesScreen(),
                    ),
                  ),
                ),
                const ProfileListDivider(),
                ProfileListTile(
                  dense: true,
                  icon: Icons.bar_chart_rounded,
                  title: 'Reading stats',
                  subtitle: 'Chapters, streaks and activity',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => StatsScreen(
                        readEvents:
                            context.read<BookmarkProvider>().readEvents,
                      ),
                    ),
                  ),
                ),
                const ProfileListDivider(),
                ProfileListTile(
                  dense: true,
                  icon: Icons.history_rounded,
                  title: 'Reading history',
                  subtitle: 'Recent chapters and session time',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ReadingHistoryScreen(),
                    ),
                  ),
                ),
                const ProfileListDivider(),
                Builder(
                  builder: (context) {
                    final storageSummary =
                        context.select<DownloadService?, String>(
                      (d) => _dataStorageSummary(d),
                    );
                    return ProfileListTile(
                      dense: true,
                      icon: Icons.storage_rounded,
                      title: 'Data & storage',
                      subtitle: storageSummary,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DataStorageScreen(),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            // System
            ProfileListCard(
              children: [
                ProfileListTile(
                  dense: true,
                  icon: Icons.settings_outlined,
                  title: 'Settings',
                  subtitle: 'Appearance, reader, browsing & tracking',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
                ),
                const ProfileListDivider(),
                ProfileListTile(
                  dense: true,
                  icon: Icons.info_outline_rounded,
                  title: 'About Koma',
                  subtitle: 'v$kKomaVersion',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AboutScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }
  Future<void> _showProfileDisplaySheet(BuildContext context) async {
    final tracker = context.read<TrackerProvider?>();
    if (tracker == null) return;
    final connected = tracker.connectedTrackers;
    if (connected.isEmpty) return;

    await showKomaGlassSheet<void>(
      context: context,
      title: 'Profile display',
      subtitle: 'Choose which tracker profile appears at the top of Profile.',
      builder: (sheetCtx) {
        final colors = sheetCtx.komaColors;
        final active = tracker.effectiveProfileTracker;
        final divider = sheetCtx.komaHairline(
          Colors.white.withValues(alpha: 0.08),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final service in connected) ...[
                Builder(
                  builder: (_) {
                    final acct = tracker.accountFor(service);
                    final username = acct?.username.trim() ?? '';
                    final avatarUrl = acct?.avatarUrl.trim() ?? '';
                    final selected = active == service;
                    return ListTile(
                      key: Key('profile_display_option_${service.id}'),
                      leading: avatarUrl.isNotEmpty
                          ? CircleAvatar(
                              radius: 19,
                              backgroundColor: colors.surfaceHigh,
                              backgroundImage:
                                  KomaImageCaches.avatarImageProvider(
                                avatarUrl,
                              ),
                            )
                          : TrackerLogo(
                              service: service,
                              size: 38,
                              borderRadius: 10,
                            ),
                      title: Text(
                        username.isNotEmpty ? username : service.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sheetCtx.komaText.bodyStrong,
                      ),
                      subtitle: Text(
                        service.displayName,
                        style: sheetCtx.komaText.meta,
                      ),
                      trailing: selected
                          ? Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: colors.primary,
                            )
                          : null,
                      onTap: () {
                        tracker.setProfileDisplayTracker(service.id);
                        Navigator.of(sheetCtx).pop();
                      },
                    );
                  },
                ),
              ],
              ListTile(
                key: const Key('profile_display_option_local'),
                leading: SizedBox(
                  width: 38,
                  height: 38,
                  child: Center(
                    child: const KomaVectorLogo(
                      width: 34,
                      showWordmark: false,
                    ),
                  ),
                ),
                title: Text(
                  'Local library',
                  style: sheetCtx.komaText.bodyStrong,
                ),
                subtitle: Text(
                  'Default Koma mark',
                  style: sheetCtx.komaText.meta,
                ),
                trailing: active == null
                    ? Icon(
                        Icons.check_circle_rounded,
                        size: 20,
                        color: colors.primary,
                      )
                    : null,
                onTap: () {
                  tracker.setProfileDisplayTracker('local');
                  Navigator.of(sheetCtx).pop();
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Divider(height: 16, color: divider),
              ),
              ListTile(
                key: const Key('profile_display_manage_integrations'),
                leading: Icon(
                  Icons.tune_rounded,
                  size: 20,
                  color: colors.textMuted,
                ),
                title: Text(
                  'Manage integrations',
                  style: sheetCtx.komaText.bodyStrong,
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: colors.textMuted,
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const IntegrationsScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ProfileIdentitySwitcherPill extends StatelessWidget {
  const _ProfileIdentitySwitcherPill({
    required this.activeService,
    required this.onTap,
  });

  final TrackerServiceId? activeService;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final label =
        activeService != null ? activeService!.displayName : 'Local library';

    return Semantics(
      button: true,
      label: 'Switch displayed profile, currently $label',
      child: Material(
        color: colors.surface,
        shape: StadiumBorder(
          side: BorderSide(
            color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('profile_switch_identity_pill'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (activeService != null)
                    TrackerLogo(
                      service: activeService!,
                      size: 16,
                      borderRadius: 4,
                    )
                  else
                    Icon(
                      Icons.menu_book_rounded,
                      size: 15,
                      color: colors.textMuted,
                    ),
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.unfold_more_rounded,
                    size: 15,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Centered two-state profile banner matching Koma's classic identity header:
/// bare Koma SVG mark (no wordmark) by default, or AniList avatar & username
/// when linked. Tapping opens [IntegrationsScreen].
class _ProfileBanner extends StatelessWidget {
  const _ProfileBanner({
    required this.avatarUrl,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String avatarUrl;
  final String? title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Center(
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('profile_identity_banner'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ProfileIdentityMark(avatarUrl: avatarUrl),
                if (title != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.headline,
                  ),
                  const SizedBox(height: 3),
                ] else
                  const SizedBox(height: 10),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      subtitle,
                      style: context.komaText.meta,
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: colors.textMuted,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colors.surfaceHigh,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: colors.textPrimary),
          ),
          const SizedBox(height: 9),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: context.komaText.headline,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: context.komaText.meta.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _ProfileIdentityMark extends StatelessWidget {
  const _ProfileIdentityMark({required this.avatarUrl});

  final String avatarUrl;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    const size = 82.0;

    if (avatarUrl.isEmpty) {
      return const KomaVectorLogo(
        width: 82,
        showWordmark: false,
      );
    }

    Widget avatarErrorFallback() => Container(
          width: size,
          height: size,
          color: colors.surfaceHigh,
          alignment: Alignment.center,
          child: Icon(
            Icons.person_rounded,
            size: 36,
            color: colors.textMuted,
          ),
        );

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceHigh,
        border: Border.all(
          color: colors.primary.withValues(alpha: 0.45),
          width: 2,
        ),
      ),
      child: ClipOval(
        child: Image(
          image: KomaImageCaches.avatarImageProvider(avatarUrl),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          // Keep a clean neutral circle during initial cold fetch so the Koma
          // logo never flashes before the cached AniList avatar appears.
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) {
              return child;
            }
            return ColoredBox(color: colors.surfaceHigh);
          },
          errorBuilder: (_, _, _) => avatarErrorFallback(),
        ),
      ),
    );
  }
}

class _KomaUnfoldProfileCard extends StatelessWidget {
  const _KomaUnfoldProfileCard();

  @override
  Widget build(BuildContext context) {
    final palette = unfoldCardPaletteForSeed(kUnfoldSessionLaunchSeed);
    final tickerPaused = !TickerMode.valuesOf(context).enabled;

    return Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: palette.background,
          child: Stack(
            children: [
              // Dynamic-color Iridescence shader strictly clipped inside card bounds
              Positioned.fill(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: IgnorePointer(
                    child: UnfoldAmbientGlow(
                      palette: palette,
                      intensity: 0.80,
                      motionScale: 2.6,
                      style: UnfoldGlowStyle.iridescence,
                      isPaused: tickerPaused,
                    ),
                  ),
                ),
              ),

              // Subtle gradient scrim for crisp foreground legibility
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.black.withValues(alpha: 0.12),
                          Colors.black.withValues(alpha: 0.30),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const KomaUnfoldArchiveScreen(),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 13),
                    child: Row(
                      children: [
                        // Actual Koma brand logo in a crisp frosted tile
                        Container(
                          width: 42,
                          height: 42,
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.18),
                              width: 1,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(7),
                            child: Image.asset(
                              'assets/logo/Koma.png',
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'KOMA UNFOLD',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  color: Colors.white70,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.4,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Reading Recaps & Stories',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Monthly & yearly recap stories',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
