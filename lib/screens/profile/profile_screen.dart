import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/bookmark_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/app_version_service.dart';
import '../../services/download_service.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/koma_vector_logo.dart';
import '../../widgets/shell_metrics.dart';
import '../extensions/extensions_screen.dart';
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
    final installed = MihonExtensionService.instance.installed;
    if (installed.isEmpty) return 'Browse community sources';
    final hasUpdates = installed.any((e) => e.hasUpdate);
    if (hasUpdates) return '${installed.length} installed • Update available';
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

  Widget? _downloadQueueTrailing(
    BuildContext context,
    DownloadService downloads,
  ) {
    final count = downloads.totalPendingCount;
    if (count == 0) return null;
    final isPaused = downloads.isPaused;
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
    final tracker = Provider.of<TrackerProvider?>(context);
    final aniListAccount =
        (tracker != null && tracker.isConnected) ? tracker.account : null;
    final headerTitle =
        aniListAccount != null && aniListAccount.username.trim().isNotEmpty
            ? aniListAccount.username.trim()
            : null;
    final headerSubtitle =
        aniListAccount != null ? 'Connected to AniList' : 'Local library';
    final aniListAvatarUrl = aniListAccount?.avatarUrl.trim() ?? '';
    final downloads = Provider.of<DownloadService?>(context);

    return Scaffold(
      backgroundColor: context.komaColors.background,
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        // Bottom clears the floating nav pill: with extendBody the shell
        // inflates MediaQuery's bottom inset to the bar's full height.
        padding: EdgeInsets.fromLTRB(
          20,
          embedded ? MediaQuery.paddingOf(context).top + 12 : 0,
          20,
          MediaQuery.paddingOf(context).bottom + kShellBottomClearance,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (embedded)
              const SizedBox(height: 8)
            else
              const SafeArea(
                bottom: false,
                child: AppTopBar(title: 'Profile'),
              ),
            const SizedBox(height: 6),
            _CompactProfileHeader(
              avatarUrl: aniListAvatarUrl,
              title: headerTitle,
              subtitle: headerSubtitle,
              savedCount: savedCount,
              inProgressCount: inProgressCount,
            ),
            const SizedBox(height: 14),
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
                  builder: (context, _) => ProfileListTile(
                    dense: true,
                    icon: Icons.extension_rounded,
                    title: 'Extensions',
                    subtitle: _extensionsSummary(),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ExtensionsScreen(),
                      ),
                    ),
                  ),
                ),
                if (downloads != null) ...[
                  const ProfileListDivider(),
                  ProfileListTile(
                    dense: true,
                    icon: Icons.downloading_rounded,
                    title: 'Download queue',
                    subtitle: _downloadQueueSummary(downloads),
                    trailing: _downloadQueueTrailing(context, downloads),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DownloadQueueScreen(),
                      ),
                    ),
                  ),
                ],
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
                  icon: Icons.storage_rounded,
                  title: 'Data & storage',
                  subtitle: _dataStorageSummary(downloads),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DataStorageScreen(),
                    ),
                  ),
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
    );
  }
}

/// Compact horizontal identity + library-count strip that keeps Koma's
/// personal feel while leaving room for the hub rows on a single viewport.
class _CompactProfileHeader extends StatelessWidget {
  const _CompactProfileHeader({
    required this.avatarUrl,
    required this.title,
    required this.subtitle,
    required this.savedCount,
    required this.inProgressCount,
  });

  final String avatarUrl;
  final String? title;
  final String subtitle;
  final int savedCount;
  final int inProgressCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _ProfileIdentityMark(avatarUrl: avatarUrl),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.title,
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: title != null
                      ? context.komaText.meta
                      : context.komaText.title,
                ),
                const SizedBox(height: 4),
                Text(
                  '$savedCount Saved  •  $inProgressCount In progress',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.meta.copyWith(
                    color: colors.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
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
    const size = 48.0;

    if (avatarUrl.isEmpty) {
      return const KomaVectorLogo(
        width: 46,
        showWordmark: false,
      );
    }

    Widget fallbackMark() => Container(
          width: size,
          height: size,
          color: colors.surfaceHigh,
          alignment: Alignment.center,
          child: const KomaVectorLogo(
            width: 30,
            showWordmark: false,
          ),
        );

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colors.primary.withValues(alpha: 0.45),
          width: 1.5,
        ),
      ),
      child: ClipOval(
        child: CachedNetworkImage(
          imageUrl: avatarUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          placeholder: (_, _) => fallbackMark(),
          errorWidget: (_, _, _) => fallbackMark(),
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
