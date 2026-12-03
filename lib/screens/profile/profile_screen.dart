import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/reader_mode.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/download_service.dart';
import '../../services/manga_preferences.dart';
import '../../services/update_settings_store.dart';
import '../backup/backup_screen.dart';
import '../integrations/integrations_screen.dart';
import '../preferences/manga_preferences_screen.dart';
import '../appearance/appearance_screen.dart';
import '../extensions/extensions_screen.dart';
import 'about_screen.dart';
import 'categories_screen.dart';
import 'crash_logs_screen.dart';
import 'local_manga_screen.dart';
import 'primary_source_sheet.dart';
import 'reader_settings_screen.dart';
import 'update_settings_screen.dart';
import '../../services/crash_log_service.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../models/appearance_settings.dart';
import '../stats/stats_screen.dart';
import '../unfold/unfold_ambient_glow.dart';
import '../unfold/unfold_archive_screen.dart';
import '../unfold/unfold_visuals.dart';
import '../../providers/theme_provider.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/source_logo.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/downloaded_manga_sheet.dart';
import '../../widgets/koma_vector_logo.dart';
import 'download_queue_screen.dart';
import '../../widgets/shell_metrics.dart';
import '../../services/app_version_service.dart';
import '../../widgets/glass/glass.dart';

/// Release label shown in Profile > About Koma and the About dialog. Dynamically
/// resolved from pubspec.yaml via [AppVersionService].
String get kKomaVersion => AppVersionService.instance.displayVersion;

/// Local profile overview: reading stats, integrations, and settings.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.embedded = false});

  /// When true the screen lives inside the bottom-nav shell and shows no
  /// back button.
  final bool embedded;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _autoDownloadNext = false;
  bool _autoDownloadWifiOnly = true;

  /// The global default reading mode (SharedPreferences `reader_mode`,
  /// the same key the reader used to write). Series without their own
  /// per-series override fall back to this.
  ReaderMode _defaultMode = ReaderMode.ltr;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      final stored = prefs.getString('reader_mode');
      setState(() {
        _autoDownloadNext = prefs.getBool('reader_auto_download_next') ?? false;
        _autoDownloadWifiOnly =
            prefs.getBool('reader_auto_download_wifi_only') ?? true;
        if (stored != null) {
          for (final mode in ReaderMode.values) {
            if (mode.name == stored) _defaultMode = mode;
          }
        }
      });
    });
  }

  /// Opens the primary-source picker. Rows read the live [CatalogProvider]
  /// so the sheet always shows the current selection when reopened.
  ///
  /// The body is a scrolling list ([PrimarySourceSheet]): the glass sheet caps
  /// its own height, so a Column silently clipped every extension past the cap.
  void _showSourcePicker() {
    final catalog = context.read<CatalogProvider>();
    showKomaGlassSheet<void>(
      context: context,
      title: 'Primary source',
      builder: (sheetContext) => PrimarySourceSheet(
        onSelected: (id) async {
          final navigator = Navigator.of(sheetContext);
          if (navigator.mounted) navigator.pop();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await catalog.setPrimarySource(id);
        },
      ),
    );
  }

  /// Combined summary for the downloaded manga row: series count, chapter count,
  /// and total bytes (e.g. '1 series • 3 chapters (1.2 MB)'), or a friendly empty note.
  String? _downloadedTitlesSummary(BuildContext context) {
    final downloads = Provider.of<DownloadService?>(context);
    if (downloads == null) return null;
    final store = downloads.store;
    final count = store.titles.values
        .where((t) => (t['chapters'] as Map<String, dynamic>? ?? const {}).isNotEmpty)
        .length;
    final chapters = store.totalChapterCount;
    if (chapters == 0) return 'No downloaded manga';
    final seriesLabel = '$count series';
    final chapterLabel = '$chapters chapter${chapters == 1 ? '' : 's'}';
    return '$seriesLabel • $chapterLabel (${_formatBytes(store.totalBytes)})';
  }

  String _extensionsSummary(BuildContext context) {
    final installed = MihonExtensionService.instance.installed;
    if (installed.isEmpty) return 'Browse community sources';
    final hasUpdates = installed.any((e) => e.hasUpdate);
    if (hasUpdates) return '${installed.length} installed • Update available';
    return '${installed.length} installed';
  }

  String _downloadQueueSummary(BuildContext context) {
  final downloads = Provider.of<DownloadService?>(context);
  if (downloads == null) return 'No active downloads';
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

Widget? _downloadQueueTrailing(BuildContext context) {
  final downloads = Provider.of<DownloadService?>(context);
  final count = downloads?.totalPendingCount ?? 0;
  if (count == 0) return null;
  final isPaused = downloads?.isPaused ?? false;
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

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    final kb = bytes / 1024;
    return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  }
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

  Future<void> _reloadReaderPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final stored = prefs.getString('reader_mode');
    setState(() {
      _autoDownloadNext = prefs.getBool('reader_auto_download_next') ?? false;
      _autoDownloadWifiOnly =
          prefs.getBool('reader_auto_download_wifi_only') ?? true;
      if (stored != null) {
        for (final mode in ReaderMode.values) {
          if (mode.name == stored) _defaultMode = mode;
        }
      }
    });
  }

  /// Opens the dedicated Reader settings page (default mode, scaling, display,
  /// HUD, navigation, and offline reading).
  Future<void> _openReaderSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ReaderSettingsScreen(),
      ),
    );
    await _reloadReaderPrefs();
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = context.watch<BookmarkProvider>();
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
    final primarySourceId = context.select<CatalogProvider, String>(
      (catalog) => catalog.primarySource.id,
    );
    final sourceName = context.select<CatalogProvider, String>(
      (catalog) => catalog.primarySource.name,
    );
    final theme = context.watch<ThemeProvider>();

    return Scaffold(
      backgroundColor: context.komaColors.background,
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        // Bottom clears the floating nav pill: with extendBody the shell
        // inflates MediaQuery's bottom inset to the bar's full height.
        padding: EdgeInsets.fromLTRB(
          20,
          widget.embedded ? MediaQuery.paddingOf(context).top + 16 : 0,
          20,
          MediaQuery.paddingOf(context).bottom + kShellBottomClearance,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.embedded)
              const SizedBox(height: 16)
            else
              const SafeArea(
                bottom: false,
                child: AppTopBar(title: 'Profile'),
              ),
            const SizedBox(height: 6),
            // Two-state identity header: bare Koma SVG mark (no wordmark) by
            // default, or AniList profile avatar & username when linked.
            Center(
              child: Column(
                children: [
                  _ProfileIdentityMark(avatarUrl: aniListAvatarUrl),
                  if (headerTitle != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      headerTitle,
                      style: context.komaText.headline,
                    ),
                    const SizedBox(height: 3),
                  ] else
                    const SizedBox(height: 10),
                  Text(
                    headerSubtitle,
                    style: context.komaText.meta,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    icon: Icons.bookmark_rounded,
                    value: '${bookmarks.bookmarkCount}',
                    label: 'Saved',
                    color: AppColors.success,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _StatTile(
                    icon: Icons.local_fire_department_rounded,
                    value: '${bookmarks.inProgress.length}',
                    label: 'In progress',
                    color: context.komaColors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const _KomaUnfoldProfileCard(),
            const SizedBox(height: 16),
            // Feature surfaces keep their own cards: the recap, the
            // AniList link and the statistics are destinations, not
            // settings, so they are not filed under a settings heading.
            _SettingsCard(children: [
              _SettingsTile(
                icon: Icons.sync_rounded,
                title: 'Integrations',
                subtitle: 'AniList tracking',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const IntegrationsScreen()),
                ),
              ),
              const _SettingsDivider(),
              _SettingsTile(
                icon: Icons.backup_rounded,
                title: 'Backup & restore',
                subtitle: 'Export or restore your library',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const BackupScreen()),
                ),
              ),
              const _SettingsDivider(),
              _SettingsTile(
                icon: Icons.bar_chart_rounded,
                title: 'Reading stats',
                subtitle: 'Chapters, streaks and activity',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StatsScreen(
                      readEvents: context.read<BookmarkProvider>().readEvents,
                    ),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 20),
            _SettingsGroup(
              label: 'Reading',
              children: [
                _SettingsTile(
                  icon: Icons.auto_stories_rounded,
                  title: 'Reader settings',
                  subtitle: _defaultMode.label,
                  onTap: _openReaderSettings,
                ),
                const _SettingsDivider(),
                ListenableBuilder(
                  listenable: MihonExtensionService.instance,
                  builder: (context, _) {
                    final incognito =
                        MihonExtensionService.instance.globalIncognito;
                    return _SettingsTile(
                      icon: Icons.visibility_off_rounded,
                      title: 'Incognito mode',
                      subtitle: incognito
                          ? 'Pauses reading history and chapter progress'
                          : 'Pause reading history across all sources',
                      trailing: Switch.adaptive(
                        value: incognito,
                        onChanged: (v) =>
                            MihonExtensionService.instance.setGlobalIncognito(v),
                      ),
                      onTap: () => MihonExtensionService.instance
                          .setGlobalIncognito(!incognito),
                    );
                  },
                ),
                const _SettingsDivider(),
                Builder(
                  builder: (context) {
                    UpdateSettingsStore? store;
                    try {
                      store = context.watch<UpdateSettingsStore?>();
                    } catch (_) {}
                    final activeStore = store ?? UpdateSettingsStore.instance;
                    return ListenableBuilder(
                      listenable: activeStore,
                      builder: (context, _) => _SettingsTile(
                        icon: Icons.notifications_rounded,
                        title: 'Library & Chapter Updates',
                        subtitle:
                            '${activeStore.interval.label} • Smart Update rules',
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const UpdateSettingsScreen(),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const _SettingsDivider(),
                _SettingsTile(
                  icon: Icons.label_outline_rounded,
                  title: 'Categories',
                  subtitle: bookmarks.categoryNames.isEmpty
                      ? 'Organize your library'
                      : '${bookmarks.categoryNames.length} '
                          '${bookmarks.categoryNames.length == 1 ? 'category' : 'categories'}',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const CategoriesScreen(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _SettingsGroup(
              label: 'Browsing',
              children: [
                _SettingsTile(
                  leading: SourceLogo(sourceId: primarySourceId, size: 22, borderRadius: 5),
                  title: 'Primary source',
                  subtitle: sourceName,
                  onTap: _showSourcePicker,
                ),
                const _SettingsDivider(),
                _SettingsTile(
                  icon: Icons.tune_rounded,
                  title: 'Manga Preferences',
                  subtitle: 'Choose what shows while browsing',
                  onTap: () {
                    final catalog = context.read<CatalogProvider>();
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MangaPreferencesScreen(
                          // The provider's LIVE store - a copy would never
                          // reach the filter.
                          store: catalog.mangaPreferences ??
                              MangaPreferencesStore(),
                          catalog: catalog,
                        ),
                      ),
                    );
                  },
                ),
                const _SettingsDivider(),
                _SettingsTile(
                  icon: Icons.extension_rounded,
                  title: 'Extensions',
                  subtitle: _extensionsSummary(context),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ExtensionsScreen(),
                      ),
                    );
                  },
                ),
                const _SettingsDivider(),
                _SettingsTile(
                  icon: Icons.palette_outlined,
                  title: 'Appearance',
                  subtitle:
                      '${theme.preset.label} • ${theme.mode.label}${theme.pureBlack && theme.mode != ThemeModeOption.light ? ' (AMOLED)' : ''}',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const AppearanceScreen(),
                    ),
                  ),
                ),
              ],
            ),
            if (_downloadedTitlesSummary(context) != null) ...[
              const SizedBox(height: 20),
              _SettingsGroup(
                label: 'Downloads',
                children: [
                  _SettingsTile(
                    icon: Icons.downloading_rounded,
                    title: 'Download queue',
                    subtitle: _downloadQueueSummary(context),
                    trailing: _downloadQueueTrailing(context),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const DownloadQueueScreen(),
                      ),
                    ),
                  ),
                  const _SettingsDivider(),
                  _SettingsTile(
                    icon: Icons.download_for_offline_outlined,
                    title: 'Downloaded manga',
                    subtitle: _downloadedTitlesSummary(context),
                    onTap: () => showDownloadedMangaSheet(context),
                  ),
                  const _SettingsDivider(),
                  _SettingsTile(
                    icon: Icons.folder_zip_outlined,
                    title: 'Local manga',
                    subtitle: 'Read .cbz, .zip, and local folders',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const LocalMangaScreen(),
                      ),
                    ),
                  ),
                  const _SettingsDivider(),
                  _SettingsTile(
                    icon: Icons.auto_awesome_motion_rounded,
                    title: 'Auto-download next chapter',
                    subtitle: _autoDownloadNext
                        ? (_autoDownloadWifiOnly ? 'Wi-Fi only' : 'Wi-Fi & mobile data')
                        : 'Save next chapter while reading',
                    trailing: Switch.adaptive(
                      value: _autoDownloadNext,
                      onChanged: (v) async {
                        setState(() => _autoDownloadNext = v);
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool('reader_auto_download_next', v);
                      },
                    ),
                    onTap: () async {
                      final next = !_autoDownloadNext;
                      setState(() => _autoDownloadNext = next);
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool('reader_auto_download_next', next);
                    },
                  ),
                  if (_autoDownloadNext) ...[
                    const _SettingsDivider(),
                    _SettingsTile(
                      icon: Icons.wifi_rounded,
                      title: 'Auto-download on Wi-Fi only',
                      subtitle: 'Pause auto-downloads on mobile data',
                      trailing: Switch.adaptive(
                        value: _autoDownloadWifiOnly,
                        onChanged: (v) async {
                          setState(() => _autoDownloadWifiOnly = v);
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setBool(
                              'reader_auto_download_wifi_only', v);
                        },
                      ),
                      onTap: () async {
                        final next = !_autoDownloadWifiOnly;
                        setState(() => _autoDownloadWifiOnly = next);
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool(
                            'reader_auto_download_wifi_only', next);
                      },
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 20),
            _SettingsCard(children: [
              _SettingsTile(
                icon: Icons.info_outline_rounded,
                title: 'About Koma',
                subtitle: 'v$kKomaVersion',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AboutScreen(),
                  ),
                ),
              ),
              const _SettingsDivider(),
              ListenableBuilder(
                listenable: CrashLogService.instance,
                builder: (context, _) => _SettingsTile(
                  icon: Icons.bug_report_outlined,
                  title: 'Crash & Error Logs',
                  subtitle: CrashLogService.instance.summaryText,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const CrashLogsScreen(),
                    ),
                  ),
                ),
              ),
            ]),
          ],
        ),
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
    const size = 84.0;

    if (avatarUrl.isEmpty) {
      return const KomaVectorLogo(
        width: 82,
        showWordmark: false,
      );
    }

    Widget fallbackMark() => Container(
          width: size,
          height: size,
          color: colors.surfaceHigh,
          alignment: Alignment.center,
          child: const KomaVectorLogo(
            width: 48,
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
          width: 2,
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

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: context.komaColors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(height: 9),
          // scan-down guard: a long count in a narrow 3-up tile must never
          // ellipsize the headline metric.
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

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return KomaGlassCard(
      child: Column(children: children),
    );
  }
}

/// A labelled group of settings rows.
///
/// The profile used to be one long card with a dozen unrelated rows, which
/// read as a wall. Grouping them under short headings gives each block a
/// name without adding a screen.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            label.toUpperCase(),
            style: context.komaText.eyebrow,
          ),
        ),
        _SettingsCard(children: children),
      ],
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      color: context.komaHairline(const Color(0x12FFFFFF)),
      height: 1,
      indent: 58,
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  }) : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      leading: leading ?? (icon != null ? Icon(icon, size: 21, color: colors.textMuted) : null),
      title: Text(
        title,
        style: context.komaText.bodyStrong,
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              style: context.komaText.bodySmall,
            )
          : null,
      trailing: trailing ??
          Icon(Icons.chevron_right_rounded, color: colors.textMuted),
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
                        horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        // Actual Koma brand logo in a crisp frosted tile
                        Container(
                          width: 44,
                          height: 44,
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
                        // Titles and Description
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

