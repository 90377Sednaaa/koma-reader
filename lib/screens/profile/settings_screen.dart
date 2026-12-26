import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/appearance_settings.dart';
import '../../models/reader_mode.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/app_lock_service.dart';
import '../../services/crash_log_service.dart';
import '../../services/download_cleanup_prefs.dart';
import '../../services/download_service.dart';
import '../../services/manga_preferences.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../services/secure_screen_service.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_snackbar.dart';
import '../../widgets/source_logo.dart';
import '../appearance/appearance_screen.dart';
import '../integrations/integrations_screen.dart';
import '../preferences/manga_preferences_screen.dart';
import '../search/global_search_controller.dart';
import 'crash_logs_screen.dart';
import 'primary_source_sheet.dart';
import 'profile_list_widgets.dart';
import 'reader_settings_screen.dart';
import 'settings_search_screen.dart';
import 'update_settings_screen.dart';

const List<({String id, String label, String subtitle})> _kDohOptions = [
  (id: 'off', label: 'Off', subtitle: 'Use system DNS'),
  (id: 'cloudflare', label: 'Cloudflare', subtitle: '1.1.1.1'),
  (id: 'google', label: 'Google', subtitle: '8.8.8.8'),
  (id: 'quad9', label: 'Quad9', subtitle: '9.9.9.9'),
  (id: 'adguard', label: 'AdGuard', subtitle: '94.140.14.14'),
];

const Map<String, String> _kLanguageNames = {
  'en': 'English',
  'id': 'Indonesian',
  'es': 'Spanish',
  'pt-br': 'Portuguese (Brazil)',
  'pt': 'Portuguese',
  'fr': 'French',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
  'zh-hans': 'Chinese (Simplified)',
  'zh-hant': 'Chinese (Traditional)',
  'de': 'German',
  'it': 'Italian',
  'ru': 'Russian',
  'vi': 'Vietnamese',
  'th': 'Thai',
  'ar': 'Arabic',
  'tr': 'Turkish',
  'pl': 'Polish',
};

/// Dedicated Settings screen holding setup-once configuration separated from
/// the daily-action [ProfileScreen] hub.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _autoDownloadNext = false;
  bool _autoDownloadWifiOnly = true;
  ReaderMode _defaultMode = ReaderMode.ltr;
  String _dohProvider = 'off';
  String _selectedPane = 'appearance';

  @override
  void initState() {
    super.initState();
    unawaited(_reloadReaderPrefs());
    unawaited(_loadDohProvider());
    unawaited(SecureScreenService.instance.load());
    unawaited(AppLockService.instance.load());
    unawaited(DownloadCleanupPrefs.instance.load());
    unawaited(GlobalSearchController.loadHideEmptyPreference());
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

  Future<void> _loadDohProvider() async {
    final provider = await MihonExtensionService.instance.getDohProvider();
    if (!mounted) return;
    setState(() => _dohProvider = provider);
  }

  Future<void> _openReaderSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ReaderSettingsScreen(),
      ),
    );
    await _reloadReaderPrefs();
  }

  Future<void> _showAppLockTimeoutSheet() async {
    final service = AppLockService.instance;
    await showKomaGlassSheet<void>(
      context: context,
      title: 'App lock timeout',
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mins in AppLockService.allowedTimeouts)
            ListTile(
              title: Text(
                AppLockService.timeoutLabel(mins),
                style: sheetCtx.komaText.bodyStrong,
              ),
              trailing: service.timeoutMinutes == mins
                  ? Icon(Icons.check_rounded, color: sheetCtx.komaColors.primary)
                  : null,
              onTap: () async {
                final nav = Navigator.of(sheetCtx);
                await service.setTimeoutMinutes(mins);
                if (nav.mounted) nav.pop();
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _paneContent() => switch (_selectedPane) {
        'reader' => const ReaderSettingsScreen(),
        'updates' => const UpdateSettingsScreen(),
        'preferences' => MangaPreferencesScreen(
            store: context.read<CatalogProvider>().mangaPreferences ??
                MangaPreferencesStore(),
            catalog: context.read<CatalogProvider>(),
          ),
        'integrations' => const IntegrationsScreen(),
        _ => const AppearanceScreen(),
      };

  void _openSettingsPage(String paneKey, Widget page) {
    if (MediaQuery.sizeOf(context).width >= 840) {
      setState(() => _selectedPane = paneKey);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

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

  String _enabledLanguagesSummary(Set<String> enabled) {
    if (enabled.isEmpty) return 'All languages';
    final sorted = enabled.toList()
      ..sort((a, b) {
        if (a == 'en') return -1;
        if (b == 'en') return 1;
        return a.compareTo(b);
      });
    final acronyms = sorted.map((c) => c.toUpperCase()).toList();
    if (acronyms.length <= 4) return acronyms.join(', ');
    return '${acronyms.take(3).join(', ')} +${acronyms.length - 3}';
  }

  Future<void> _showEnabledLanguagesSheet() async {
    final extService = MihonExtensionService.instance;
    final installedCodes = extService.installedLanguageCodes();
    final allCodes = <String>[
      ...installedCodes,
      for (final code in _kLanguageNames.keys)
        if (!installedCodes.contains(code)) code,
    ];
    final selected = Set<String>.of(extService.enabledLanguages);

    await showKomaGlassSheet<void>(
      context: context,
      title: 'Enabled languages',
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final colors = ctx.komaColors;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          selected.isEmpty
                              ? 'Showing sources in all languages.'
                              : 'Only selected languages appear in source pickers.',
                          style: ctx.komaText.bodySmall,
                        ),
                      ),
                      if (selected.isNotEmpty)
                        TextButton(
                          onPressed: () {
                            selected.clear();
                            unawaited(extService.setEnabledLanguages(selected));
                            setSheetState(() {});
                          },
                          child: const Text('Show all'),
                        ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: allCodes.length,
                    itemBuilder: (_, index) {
                      final code = allCodes[index];
                      final isChecked = selected.contains(code);
                      final label = _kLanguageNames[code] ?? code.toUpperCase();
                      return CheckboxListTile(
                        value: isChecked,
                        activeColor: colors.primary,
                        controlAffinity: ListTileControlAffinity.trailing,
                        title: Row(
                          children: [
                            Text(label, style: ctx.komaText.bodyStrong),
                            const SizedBox(width: 8),
                            Text(
                              code.toUpperCase(),
                              style: ctx.komaText.meta.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                        onChanged: (checked) {
                          if (checked == true) {
                            selected.add(code);
                          } else {
                            selected.remove(code);
                          }
                          unawaited(extService.setEnabledLanguages(selected));
                          setSheetState(() {});
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _concurrencyLabel(int pagesPerHost) => switch (pagesPerHost) {
        1 => '1 page per host (Conservative)',
        2 => '2 pages per host (Balanced)',
        3 => '3 pages per host (Fast)',
        _ => '$pagesPerHost pages per host',
      };

  Future<void> _showDownloadConcurrencySheet() async {
    final prefs = DownloadCleanupPrefs.instance;
    const options = <(int, String, String)>[
      (
        1,
        '1 page per host (Default)',
        'Conservative serial downloads. Safest for rate-limited sources.',
      ),
      (
        2,
        '2 pages per host',
        'Faster chapter downloads while staying polite to image hosts.',
      ),
      (
        3,
        '3 pages per host',
        'Fastest throughput using a 3-page per-host window with rate pacing.',
      ),
    ];
    await showKomaGlassSheet<void>(
      context: context,
      title: 'Parallel page downloads',
      builder: (sheetCtx) => RadioGroup<int>(
        groupValue: prefs.maxConcurrentPagesPerHost,
        onChanged: (value) {
          if (value == null) return;
          unawaited(prefs.setMaxConcurrentPagesPerHost(value));
          Navigator.of(sheetCtx).pop();
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                'Controls how many pages download at once per image host.',
                style: sheetCtx.komaText.bodySmall,
              ),
            ),
            for (final (count, title, desc) in options)
              RadioListTile<int>(
                value: count,
                activeColor: sheetCtx.komaColors.primary,
                title: Text(title, style: sheetCtx.komaText.bodyStrong),
                subtitle: Text(
                  desc,
                  style: sheetCtx.komaText.bodySmall.copyWith(
                    color: sheetCtx.komaColors.textMuted,
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showSecureScreenSheet() async {
    final service = SecureScreenService.instance;
    await showKomaGlassSheet<void>(
      context: context,
      title: 'Secure screen',
      builder: (sheetCtx) => RadioGroup<SecureScreenMode>(
        groupValue: service.mode,
        onChanged: (mode) {
          if (mode == null) return;
          unawaited(service.setMode(mode));
          Navigator.of(sheetCtx).pop();
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                'Hides Koma previews in Recent Apps and blocks screenshots.',
                style: sheetCtx.komaText.bodySmall,
              ),
            ),
            for (final mode in SecureScreenMode.values)
              RadioListTile<SecureScreenMode>(
                value: mode,
                activeColor: sheetCtx.komaColors.primary,
                title: Text(mode.label, style: sheetCtx.komaText.bodyStrong),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  String _dohLabel(String id) {
    for (final option in _kDohOptions) {
      if (option.id == id) return option.label;
    }
    return 'Off';
  }

  Future<void> _showDohSheet() async {
    await showKomaGlassSheet<void>(
      context: context,
      title: 'DNS over HTTPS',
      builder: (sheetCtx) => RadioGroup<String>(
        groupValue: _dohProvider,
        onChanged: (id) async {
          if (id == null) return;
          Navigator.of(sheetCtx).pop();
          final applied =
              await MihonExtensionService.instance.setDohProvider(id);
          if (mounted) {
            setState(() => _dohProvider = applied);
          }
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                'Encrypts extension DNS lookups to bypass ISP domain blocks.',
                style: sheetCtx.komaText.bodySmall,
              ),
            ),
            for (final option in _kDohOptions)
              RadioListTile<String>(
                value: option.id,
                activeColor: sheetCtx.komaColors.primary,
                title: Text(option.label, style: sheetCtx.komaText.bodyStrong),
                subtitle: Text(
                  option.subtitle,
                  style: sheetCtx.komaText.bodySmall,
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearCookies() async {
    final colors = context.komaColors;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Clear cookies & WebView data?',
      content: Text(
        'Resets all extension sessions, Cloudflare clearances, and WebView site storage. Use this if an extension is stuck in a login or challenge loop.',
        style: context.komaText.bodySmall.copyWith(
          color: colors.textMuted,
          height: 1.4,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
          child: const Text('Clear'),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await MihonExtensionService.instance.clearAllCookies();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Cookies & WebView data cleared'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final primarySource =
        context.select<CatalogProvider, (String, String, String?)>(
      (catalog) {
        final s = catalog.primarySource;
        final lang = s is MihonSourceAdapter ? s.langAcronym : null;
        return (s.id, s.name, lang);
      },
    );
    final trackerState =
        context.select<TrackerProvider?, (int, String?, String?)>(
      (t) {
        if (t == null) return (0, null, null);
        final connected = t.connectedTrackers;
        if (connected.isEmpty) return (0, null, null);
        final first = connected.first;
        final acct = t.accountFor(first);
        return (connected.length, first.displayName, acct?.username.trim());
      },
    );
    final integrationsSubtitle = switch (trackerState.$1) {
      0 => 'Trackers & suggestions',
      1 => (trackerState.$3?.isNotEmpty ?? false)
          ? 'Connected as ${trackerState.$3}'
          : 'Connected to ${trackerState.$2}',
      final count => '$count trackers connected',
    };
    final hasDownloads = context.read<DownloadService?>() != null;

    final sourceSubtitle = primarySource.$3 != null
        ? '${primarySource.$2} (${primarySource.$3})'
        : primarySource.$2;

    final isTwoPane = MediaQuery.sizeOf(context).width >= 840;
    Widget buildListBody(double topInset) => SingleChildScrollView(
      clipBehavior: Clip.none,
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        20,
        topInset + 12,
        20,
        MediaQuery.paddingOf(context).bottom + 32,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProfileSectionGroup(
            label: 'General',
            children: [
              ProfileListTile(
                icon: Icons.palette_outlined,
                title: 'Appearance',
                subtitle:
                    '${theme.preset.label} • ${theme.mode.label}${theme.pureBlack && theme.mode != ThemeModeOption.light ? ' (AMOLED)' : ''}',
                onTap: () => _openSettingsPage(
                  'appearance',
                  const AppearanceScreen(),
                ),
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          icon: Icons.auto_stories_rounded,
                          title: 'Reader settings',
                          subtitle: _defaultMode.label,
                          onTap: _openReaderSettings,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ProfileSectionGroup(
                      label: 'Library & browsing',
                      children: [
                        Builder(
                          builder: (context) {
                            UpdateSettingsStore? store;
                            try {
                              store = context.watch<UpdateSettingsStore?>();
                            } catch (_) {}
                            final activeStore =
                                store ?? UpdateSettingsStore.instance;
                            return ListenableBuilder(
                              listenable: activeStore,
                              builder: (context, _) => ProfileListTile(
                                icon: Icons.notifications_rounded,
                                title: 'Library & Chapter Updates',
                                subtitle:
                                    '${activeStore.interval.label} • Smart Update rules',
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const UpdateSettingsScreen(),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          leading: SourceLogo(
                            sourceId: primarySource.$1,
                            size: 22,
                            borderRadius: 5,
                          ),
                          title: 'Primary source',
                          subtitle: sourceSubtitle,
                          onTap: _showSourcePicker,
                        ),
                        const ProfileListDivider(),
                        ListenableBuilder(
                          listenable: MihonExtensionService.instance,
                          builder: (context, _) => ProfileListTile(
                            icon: Icons.translate_rounded,
                            title: 'Enabled languages',
                            subtitle: _enabledLanguagesSummary(
                              MihonExtensionService.instance.enabledLanguages,
                            ),
                            onTap: _showEnabledLanguagesSheet,
                          ),
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          icon: Icons.tune_rounded,
                          title: 'Manga Preferences',
                          subtitle: 'Choose what shows while browsing',
                          onTap: () {
                            final catalog = context.read<CatalogProvider>();
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => MangaPreferencesScreen(
                                  // The provider's LIVE store - a copy would
                                  // never reach the filter.
                                  store: catalog.mangaPreferences ??
                                      MangaPreferencesStore(),
                                  catalog: catalog,
                                ),
                              ),
                            );
                          },
                        ),
                        const ProfileListDivider(),
                        ValueListenableBuilder<bool>(
                          valueListenable:
                              GlobalSearchController.hideEmptyNotifier,
                          builder: (context, hideEmpty, _) => ProfileListTile(
                            key: const ValueKey(
                              'settings_hide_empty_search_toggle',
                            ),
                            icon: Icons.visibility_off_outlined,
                            title: 'Hide empty search results',
                            subtitle:
                                'Skip sources with no matches during global search',
                            trailing: Switch.adaptive(
                              value: hideEmpty,
                              onChanged: (v) => unawaited(
                                GlobalSearchController.setHideEmptyGlobal(v),
                              ),
                            ),
                            onTap: () => unawaited(
                              GlobalSearchController.setHideEmptyGlobal(
                                !hideEmpty,
                              ),
                            ),
                          ),
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          icon: Icons.sync_rounded,
                          title: 'Integrations',
                          subtitle: integrationsSubtitle,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const IntegrationsScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (hasDownloads) ...[
                      const SizedBox(height: 20),
                      Builder(
                        builder: (context) {
                          final downloads = context.watch<DownloadService?>();
                          return ListenableBuilder(
                            listenable: DownloadCleanupPrefs.instance,
                            builder: (context, _) {
                              final cleanup = DownloadCleanupPrefs.instance;
                              final colors = context.komaColors;
                              return ProfileSectionGroup(
                                label: 'Downloads',
                                children: [
                                  if (downloads != null) ...[
                                    ProfileListTile(
                                      key: const ValueKey(
                                        'download_wifi_only_toggle',
                                      ),
                                      icon: Icons.wifi_rounded,
                                      title: 'Wi-Fi only',
                                      subtitle:
                                          'Pause chapter downloads on mobile data',
                                      trailing: Switch.adaptive(
                                        value: downloads.wifiOnly,
                                        onChanged: (v) =>
                                            downloads.setWifiOnly(v),
                                      ),
                                      onTap: () => downloads
                                          .setWifiOnly(!downloads.wifiOnly),
                                    ),
                                    const ProfileListDivider(),
                                  ],
                                  ProfileListTile(
                                    icon: Icons.auto_awesome_motion_rounded,
                                    title: 'Auto-download next chapter',
                                    subtitle: _autoDownloadNext
                                        ? (_autoDownloadWifiOnly
                                            ? 'Wi-Fi only'
                                            : 'Wi-Fi & mobile data')
                                        : 'Save next chapter while reading',
                                    trailing: Switch.adaptive(
                                      value: _autoDownloadNext,
                                      onChanged: (v) async {
                                        setState(() => _autoDownloadNext = v);
                                        final prefs = await SharedPreferences
                                            .getInstance();
                                        await prefs.setBool(
                                          'reader_auto_download_next',
                                          v,
                                        );
                                      },
                                    ),
                                    onTap: () async {
                                      final next = !_autoDownloadNext;
                                      setState(() => _autoDownloadNext = next);
                                      final prefs = await SharedPreferences
                                          .getInstance();
                                      await prefs.setBool(
                                        'reader_auto_download_next',
                                        next,
                                      );
                                    },
                                  ),
                                  if (_autoDownloadNext) ...[
                                    const ProfileListDivider(),
                                    ProfileListTile(
                                      icon: Icons.wifi_rounded,
                                      title: 'Auto-download on Wi-Fi only',
                                      subtitle:
                                          'Pause auto-downloads on mobile data',
                                      trailing: Switch.adaptive(
                                        value: _autoDownloadWifiOnly,
                                        onChanged: (v) async {
                                          setState(() =>
                                              _autoDownloadWifiOnly = v);
                                          final prefs = await SharedPreferences
                                              .getInstance();
                                          await prefs.setBool(
                                            'reader_auto_download_wifi_only',
                                            v,
                                          );
                                        },
                                      ),
                                      onTap: () async {
                                        final next = !_autoDownloadWifiOnly;
                                        setState(() =>
                                            _autoDownloadWifiOnly = next);
                                        final prefs = await SharedPreferences
                                            .getInstance();
                                        await prefs.setBool(
                                          'reader_auto_download_wifi_only',
                                          next,
                                        );
                                      },
                                    ),
                                  ],
                                  const ProfileListDivider(),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      12,
                                      16,
                                      4,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Auto-download ahead',
                                                style: context.komaText.body
                                                    .copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: colors.textPrimary,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${cleanup.autoDownloadAheadCount} ch',
                                              style: context.komaText.label
                                                  .copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: colors.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Slider(
                                          key: const ValueKey(
                                            'download_auto_ahead_slider',
                                          ),
                                          min: DownloadCleanupPrefs
                                              .minAutoDownloadAhead
                                              .toDouble(),
                                          max: DownloadCleanupPrefs
                                              .maxAutoDownloadAhead
                                              .toDouble(),
                                          divisions: DownloadCleanupPrefs
                                                  .maxAutoDownloadAhead -
                                              DownloadCleanupPrefs
                                                  .minAutoDownloadAhead,
                                          value: cleanup.autoDownloadAheadCount
                                              .toDouble(),
                                          onChanged: (v) => cleanup
                                              .setAutoDownloadAheadCount(
                                                  v.round()),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const ProfileListDivider(),
                                  ProfileListTile(
                                    icon: Icons.auto_delete_outlined,
                                    title: 'Auto-delete after reading',
                                    subtitle:
                                        'Remove downloaded chapters once marked read',
                                    trailing: Switch.adaptive(
                                      value: cleanup.autoDeleteAfterReading,
                                      onChanged: (v) => unawaited(
                                        cleanup.setAutoDeleteAfterReading(v),
                                      ),
                                    ),
                                    onTap: () => unawaited(
                                      cleanup.setAutoDeleteAfterReading(
                                        !cleanup.autoDeleteAfterReading,
                                      ),
                                    ),
                                  ),
                                  const ProfileListDivider(),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      12,
                                      16,
                                      4,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Keep last read chapters',
                                                style: context.komaText.body
                                                    .copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: colors.textPrimary,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              cleanup.removeAfterReadSlots == 0
                                                  ? 'Immediate'
                                                  : '${cleanup.removeAfterReadSlots} ch',
                                              style: context.komaText.label
                                                  .copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: colors.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Slider(
                                          key: const ValueKey(
                                            'download_grace_slots_slider',
                                          ),
                                          min: DownloadCleanupPrefs
                                              .minRemoveAfterReadSlots
                                              .toDouble(),
                                          max: DownloadCleanupPrefs
                                              .maxRemoveAfterReadSlots
                                              .toDouble(),
                                          divisions: DownloadCleanupPrefs
                                                  .maxRemoveAfterReadSlots -
                                              DownloadCleanupPrefs
                                                  .minRemoveAfterReadSlots,
                                          value: cleanup.removeAfterReadSlots
                                              .toDouble(),
                                          onChanged: (v) => cleanup
                                              .setRemoveAfterReadSlots(
                                                  v.round()),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (cleanup.autoDeleteAfterReading) ...[
                                    const ProfileListDivider(),
                                    ProfileListTile(
                                      icon: Icons.push_pin_outlined,
                                      title: 'Keep pinned chapter',
                                      subtitle:
                                          'Protect the chapter pinned as your resume point',
                                      trailing: Switch.adaptive(
                                        value: cleanup.keepPinnedChapter,
                                        onChanged: (v) => unawaited(
                                          cleanup.setKeepPinnedChapter(v),
                                        ),
                                      ),
                                      onTap: () => unawaited(
                                        cleanup.setKeepPinnedChapter(
                                          !cleanup.keepPinnedChapter,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const ProfileListDivider(),
                                  ProfileListTile(
                                    icon: Icons.speed_rounded,
                                    title: 'Parallel page downloads',
                                    subtitle: _concurrencyLabel(
                                      cleanup.maxConcurrentPagesPerHost,
                                    ),
                                    onTap: _showDownloadConcurrencySheet,
                                  ),
                                ],
                              );
                            },
                          );
                        },
                      ),
                    ],
                    const SizedBox(height: 20),
                    ProfileSectionGroup(
                      label: 'Security & privacy',
                      children: [
                        ListenableBuilder(
                          listenable: SecureScreenService.instance,
                          builder: (context, _) => ProfileListTile(
                            icon: Icons.shield_outlined,
                            title: 'Secure screen',
                            subtitle: SecureScreenService.instance.mode.label,
                            onTap: _showSecureScreenSheet,
                          ),
                        ),
                        const ProfileListDivider(),
                        ListenableBuilder(
                          listenable: AppLockService.instance,
                          builder: (context, _) {
                            final lock = AppLockService.instance;
                            return Column(
                              children: [
                                SwitchListTile(
                                  key: const ValueKey('settings_app_lock_switch'),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 2,
                                  ),
                                  secondary: Icon(
                                    Icons.fingerprint_rounded,
                                    size: 20,
                                    color: context.komaColors.textMuted,
                                  ),
                                  title: Text(
                                    'App lock',
                                    style: context.komaText.bodyStrong,
                                  ),
                                  subtitle: Text(
                                    'Require biometrics or device credential',
                                    style: context.komaText.bodySmall,
                                  ),
                                  value: lock.enabled,
                                  onChanged: (v) async {
                                    if (!v) {
                                      await lock.setEnabled(false);
                                      return;
                                    }
                                    final available =
                                        await lock.canAuthenticate();
                                    if (!available) {
                                      if (!context.mounted) return;
                                      showKomaSnackbar(
                                        context,
                                        message:
                                            'Set up a screen lock or biometric in Android Settings first.',
                                      );
                                      return;
                                    }
                                    await lock.setEnabled(true);
                                  },
                                ),
                                if (lock.enabled) ...[
                                  const ProfileListDivider(),
                                  ProfileListTile(
                                    icon: Icons.timer_outlined,
                                    title: 'Lock timeout',
                                    subtitle: AppLockService.timeoutLabel(
                                      lock.timeoutMinutes,
                                    ),
                                    onTap: _showAppLockTimeoutSheet,
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ProfileSectionGroup(
                      label: 'Advanced',
                      children: [
                        ProfileListTile(
                          icon: Icons.dns_outlined,
                          title: 'DNS over HTTPS',
                          subtitle: _dohLabel(_dohProvider),
                          onTap: _showDohSheet,
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          icon: Icons.cookie_outlined,
                          title: 'Clear cookies & WebView data',
                          subtitle: 'Reset extension logins and Cloudflare state',
                          onTap: _confirmClearCookies,
                        ),
                        const ProfileListDivider(),
                        ListenableBuilder(
                          listenable: CrashLogService.instance,
                          builder: (context, _) => ProfileListTile(
                            icon: Icons.bug_report_outlined,
                            title: 'Crash & Error Logs',
                            subtitle: CrashLogService.instance.summaryText,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const CrashLogsScreen(),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );

    return Scaffold(
      backgroundColor: context.komaColors.background,
      body: isTwoPane
          ? SafeArea(
              bottom: false,
              child: Column(
                children: [
                  AppTopBar(
                    title: 'Settings',
                    plainBack: true,
                    actions: [
                      IconButton(
                        key: const ValueKey('settings_search_button'),
                        tooltip: 'Search settings',
                        icon: Icon(
                          Icons.search_rounded,
                          size: 21,
                          color: context.komaColors.textPrimary,
                        ),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsSearchScreen(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: Row(
                      key: const ValueKey('settings_two_pane'),
                      children: [
                        SizedBox(width: 340, child: buildListBody(0)),
                        VerticalDivider(
                          width: 1,
                          color: context.komaHairline(
                            Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        Expanded(
                          child: KeyedSubtree(
                            key: ValueKey('settings_pane_$_selectedPane'),
                            child: _paneContent(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : KomaFrostedPageLayout(
              topBar: AppTopBar(
                title: 'Settings',
                plainBack: true,
                actions: [
                  IconButton(
                    key: const ValueKey('settings_search_button'),
                    tooltip: 'Search settings',
                    icon: Icon(
                      Icons.search_rounded,
                      size: 21,
                      color: context.komaColors.textPrimary,
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SettingsSearchScreen(),
                      ),
                    ),
                  ),
                ],
              ),
              bodyBuilder: (context, topInset) => buildListBody(topInset),
            ),
    );
  }
}
