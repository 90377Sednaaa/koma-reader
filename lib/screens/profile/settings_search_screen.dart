import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/catalog_provider.dart';
import '../../services/manga_preferences.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';
import '../appearance/appearance_screen.dart';
import '../extensions/extension_languages_screen.dart';
import '../extensions/extension_repos_screen.dart';
import '../integrations/integrations_screen.dart';
import '../preferences/manga_preferences_screen.dart';
import 'about_screen.dart';
import 'crash_logs_screen.dart';
import 'data_storage_screen.dart';
import 'download_queue_screen.dart';
import 'reader_settings_screen.dart';
import 'update_settings_screen.dart';

/// One searchable entry in [kSettingsSearchIndex].
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.breadcrumb,
    required this.keywords,
    required this.destination,
  });

  final String id;
  final String title;
  final String subtitle;
  final String breadcrumb;
  final List<String> keywords;
  final String destination;
}

const List<SettingsSearchEntry> kSettingsSearchIndex = [
  SettingsSearchEntry(
    id: 'appearance_theme',
    title: 'Theme & presets',
    subtitle: 'Mode, color presets, custom colors, surface tint, AMOLED',
    breadcrumb: 'General • Appearance',
    keywords: [
      'dark',
      'light',
      'amoled',
      'oled',
      'preset',
      'color',
      'theme',
      'custom',
      'tint',
      'surface',
      'background',
    ],
    destination: 'appearance',
  ),
  SettingsSearchEntry(
    id: 'appearance_font_size',
    title: 'Font size',
    subtitle: 'Small, medium, large, or system text scale',
    breadcrumb: 'General • Appearance',
    keywords: ['font', 'text', 'size', 'scale', 'small', 'medium', 'large', 'system'],
    destination: 'appearance',
  ),
  SettingsSearchEntry(
    id: 'dynamic_cover_theme',
    title: 'Dynamic cover theme',
    subtitle: 'Tint manga details & reader from cover art',
    breadcrumb: 'General • Appearance',
    keywords: ['cover', 'palette', 'seed', 'material you', 'monet', 'color'],
    destination: 'appearance',
  ),
  SettingsSearchEntry(
    id: 'date_format',
    title: 'Date format',
    subtitle: 'Relative or absolute timestamps',
    breadcrumb: 'General • Appearance',
    keywords: ['time', 'calendar', 'relative', 'date'],
    destination: 'appearance',
  ),
  SettingsSearchEntry(
    id: 'reader_mode',
    title: 'Default reading mode',
    subtitle: 'LTR, RTL, vertical webtoon, page gaps',
    breadcrumb: 'Reading • Reader',
    keywords: ['ltr', 'rtl', 'vertical', 'webtoon', 'paged', 'direction'],
    destination: 'reader',
  ),
  SettingsSearchEntry(
    id: 'reader_crop',
    title: 'Crop page borders',
    subtitle: 'Trim uniform white or black margins',
    breadcrumb: 'Reading • Reader',
    keywords: ['trim', 'margins', 'border', 'crop', 'webtoon'],
    destination: 'reader',
  ),
  SettingsSearchEntry(
    id: 'reader_orientation',
    title: 'Orientation lock',
    subtitle: 'Free, portrait, or landscape lock',
    breadcrumb: 'Reading • Reader',
    keywords: ['rotate', 'portrait', 'landscape', 'orientation'],
    destination: 'reader',
  ),
  SettingsSearchEntry(
    id: 'reader_keep_screen_on',
    title: 'Keep screen on',
    subtitle: 'Prevent screen timeout while reading',
    breadcrumb: 'Reading • Reader',
    keywords: ['wakelock', 'awake', 'sleep', 'timeout', 'screen'],
    destination: 'reader',
  ),
  SettingsSearchEntry(
    id: 'reader_auto_scroll',
    title: 'Auto-scroll speed',
    subtitle: 'Continuous hands-free vertical or paged scrolling',
    breadcrumb: 'Reading • Reader',
    keywords: ['autoscroll', 'scroll', 'speed', 'hands-free'],
    destination: 'reader',
  ),
  SettingsSearchEntry(
    id: 'reader_prefetch',
    title: 'Prefetch pages ahead',
    subtitle: 'Cache upcoming pages before you flip',
    breadcrumb: 'Reading • Reader',
    keywords: ['preload', 'cache', 'prefetch', 'pages'],
    destination: 'reader',
  ),
  SettingsSearchEntry(
    id: 'updates_schedule',
    title: 'Automatic chapter updates',
    subtitle: 'Smart updates, release cadence, Wi-Fi & charging',
    breadcrumb: 'Library • Updates',
    keywords: ['updates', 'schedule', 'notifications', 'wifi', 'charging'],
    destination: 'updates',
  ),
  SettingsSearchEntry(
    id: 'enabled_languages',
    title: 'Enabled languages',
    subtitle: 'Toggle English, Multi, and source languages',
    breadcrumb: 'Library & browsing',
    keywords: [
      'language',
      'languages',
      'english',
      'multi',
      'filter',
      'translate',
    ],
    destination: 'enabled_languages',
  ),
  SettingsSearchEntry(
    id: 'extension_store',
    title: 'Extension store',
    subtitle: 'Manage extension repository links for browsing',
    breadcrumb: 'Library & browsing',
    keywords: [
      'extension',
      'store',
      'repo',
      'repository',
      'links',
      'browse',
      'sources',
    ],
    destination: 'extension_store',
  ),
  SettingsSearchEntry(
    id: 'content_preferences',
    title: 'Content & comic preferences',
    subtitle: 'Content rating filters and hidden tags',
    breadcrumb: 'Browse • Preferences',
    keywords: ['nsfw', 'adult', 'filter', 'tags', 'genres', 'language', 'comic', 'manga'],
    destination: 'preferences',
  ),
  SettingsSearchEntry(
    id: 'trackers',
    title: 'Trackers & integrations',
    subtitle: 'AniList, MyAnimeList, Kitsu, MangaUpdates',
    breadcrumb: 'Sync • Integrations',
    keywords: ['anilist', 'mal', 'kitsu', 'mangaupdates', 'sync', 'tracker'],
    destination: 'integrations',
  ),
  SettingsSearchEntry(
    id: 'downloads_queue',
    title: 'Download queue & storage',
    subtitle: 'Active queue, offline chapters, ComicInfo.xml',
    breadcrumb: 'Data • Downloads',
    keywords: ['download', 'offline', 'queue', 'storage'],
    destination: 'downloads',
  ),
  SettingsSearchEntry(
    id: 'downloads_settings',
    title: 'Download preferences',
    subtitle: 'Wi-Fi only, auto-download ahead, keep last read chapters',
    breadcrumb: 'Settings • Downloads',
    keywords: ['wifi', 'auto-download', 'ahead', 'keep', 'grace', 'cleanup'],
    destination: 'settings',
  ),
  SettingsSearchEntry(
    id: 'data_storage',
    title: 'Data, storage & backups',
    subtitle: 'Local backups, restore, cache sizes',
    breadcrumb: 'Data • Storage',
    keywords: ['backup', 'restore', 'tachibk', 'cache', 'storage'],
    destination: 'storage',
  ),
  SettingsSearchEntry(
    id: 'security_app_lock',
    title: 'App lock & secure screen',
    subtitle: 'Biometrics, idle timeout, FLAG_SECURE',
    breadcrumb: 'Security',
    keywords: ['biometric', 'fingerprint', 'pin', 'lock', 'privacy', 'incognito'],
    destination: 'security',
  ),
  SettingsSearchEntry(
    id: 'advanced_doh',
    title: 'DNS over HTTPS',
    subtitle: 'Cloudflare, Google, Quad9, AdGuard',
    breadcrumb: 'Advanced • Network',
    keywords: ['dns', 'doh', 'network', 'cloudflare', 'cookies'],
    destination: 'advanced',
  ),
  SettingsSearchEntry(
    id: 'crash_logs',
    title: 'Crash & error logs',
    subtitle: 'Inspect diagnostic stack traces',
    breadcrumb: 'Advanced',
    keywords: ['crash', 'error', 'debug', 'logs'],
    destination: 'logs',
  ),
  SettingsSearchEntry(
    id: 'about_koma',
    title: 'About Koma',
    subtitle: 'Version, updates, and credits',
    breadcrumb: 'System',
    keywords: ['version', 'update', 'about', 'license'],
    destination: 'about',
  ),
];

/// Case-insensitive multi-token search over [kSettingsSearchIndex].
List<SettingsSearchEntry> searchSettingsIndex(String query) {
  final tokens = query
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return kSettingsSearchIndex;
  return [
    for (final entry in kSettingsSearchIndex)
      if (tokens.every(
        (t) =>
            entry.title.toLowerCase().contains(t) ||
            entry.subtitle.toLowerCase().contains(t) ||
            entry.breadcrumb.toLowerCase().contains(t) ||
            entry.keywords.any((k) => k.toLowerCase().contains(t)),
      ))
        entry,
  ];
}

class SettingsSearchScreen extends StatefulWidget {
  const SettingsSearchScreen({super.key});

  @override
  State<SettingsSearchScreen> createState() => _SettingsSearchScreenState();
}

class _SettingsSearchScreenState extends State<SettingsSearchScreen> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _open(SettingsSearchEntry entry) {
    CatalogProvider? catalog;
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    final Widget? target = switch (entry.destination) {
      'appearance' => const AppearanceScreen(),
      'reader' => const ReaderSettingsScreen(),
      'updates' => const UpdateSettingsScreen(),
      'enabled_languages' => const ExtensionLanguagesScreen(),
      'extension_store' => const ExtensionReposScreen(),
      'preferences' => MangaPreferencesScreen(
          store: catalog?.mangaPreferences ?? MangaPreferencesStore(),
          catalog: catalog,
        ),
      'integrations' => const IntegrationsScreen(),
      'downloads' => const DownloadQueueScreen(),
      'storage' => const DataStorageScreen(),
      'logs' => const CrashLogsScreen(),
      'about' => const AboutScreen(),
      _ => null,
    };
    if (target == null) {
      Navigator.of(context).pop(entry.destination);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => target),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hits = searchSettingsIndex(_query);

    return Scaffold(
      backgroundColor: colors.background,
      body: KomaFrostedPageLayout(
        topBar: SizedBox(
          height: kKomaAppTopBarHeight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    size: 24,
                    color: colors.textPrimary,
                  ),
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    key: const ValueKey('settings_search_field'),
                    controller: _ctrl,
                    autofocus: true,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'Search settings...',
                      filled: false,
                      fillColor: Colors.transparent,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _ctrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        bodyBuilder: (context, topInset) => hits.isEmpty
            ? Padding(
                padding: EdgeInsets.only(top: topInset),
                child: Center(
                  child: Text(
                    'No matching settings.',
                    style: context.komaText.bodySmall.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ),
              )
            : ListView.separated(
                clipBehavior: Clip.none,
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  16,
                  topInset + 8,
                  16,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
              itemCount: hits.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final entry = hits[index];
                return Material(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: ValueKey('settings_hit_${entry.id}'),
                    title: Text(entry.title, style: context.komaText.bodyStrong),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.subtitle,
                          style: context.komaText.bodySmall.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          entry.breadcrumb,
                          style: context.komaText.meta.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: colors.textMuted,
                    ),
                    onTap: () => _open(entry),
                  ),
                );
              },
            ),
      ),
    );
  }
}
