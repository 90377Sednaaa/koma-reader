import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';

/// Offline-readable Privacy Policy screen authored specifically for Koma's
/// 100% local-first architecture, user-added extensions, AniList integration,
/// and user privacy controls.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const List<({String title, List<String> paragraphs})> _sections = [
    (
      title: 'Overview',
      paragraphs: [
        'Koma ("your manga, your library") is a free, open-source, local-first manga reader provided as-is under the Apache License 2.0. This policy explains what stays on your device, when Koma connects to external services, and the controls you have over your data.',
        'Koma has no user accounts, no cloud backend, no advertising SDKs, and no behavioral analytics or telemetry.',
      ],
    ),
    (
      title: 'Data stored on your device',
      paragraphs: [
        'Your entire library lives strictly in private app storage on your Android device. This includes your saved titles, chapter reading positions, reading history and Koma Unfold recaps, reader display preferences, downloaded chapters, local manga folders, custom extension repositories, installed extension packages, and local backup files.',
        'Local data remains on your device until you clear it, uninstall Koma, or explicitly export a backup file.',
      ],
    ),
    (
      title: 'Third-party extensions & metadata',
      paragraphs: [
        'Koma does not host, own, bundle, or publish manga content, and ships with no built-in online sources or extension repositories. When you read local files, everything stays offline. If you choose to add external extension repositories and install extensions, your device communicates directly with those third-party services under their own terms and privacy policies.',
        'To enrich series covers, synopses, and suggestions, Koma can query AniList, MyAnimeList, Kitsu, and MangaUpdates through their public APIs. If you choose to connect tracker accounts (AniList or MyAnimeList via OAuth, or Kitsu or MangaUpdates via session login), passwords are sent once over HTTPS and never stored—only access or session tokens are stored securely in Android Keystore and used solely to synchronize your reading progress, statuses, and scores.',
      ],
    ),
    (
      title: 'App update checks',
      paragraphs: [
        'When you tap "Check for updates" or "What\'s new" in About, Koma fetches public release metadata from GitHub. These requests contain no personal details or library contents.',
      ],
    ),
    (
      title: 'Crash & diagnostic logs',
      paragraphs: [
        'When an unexpected error or extension failure occurs, Koma records a local diagnostic entry in Profile > Crash & Error Logs so you can inspect or troubleshoot issues. Diagnostic logs are never uploaded automatically; they leave your device only if you choose to copy, share, or attach them to a GitHub issue yourself.',
      ],
    ),
    (
      title: 'Your controls',
      paragraphs: [
        '• Incognito mode: Pause reading history and chapter progress globally (under Profile > Reading) or per community extension.',
        '• Cookies & WebView data: Clear stored source cookies individually from an extension\'s info screen.',
        '• Trackers & backups: Disconnect AniList, MyAnimeList, Kitsu, or MangaUpdates tracking, export or delete local backups, or clear diagnostic crash logs at any time.',
      ],
    ),
    (
      title: 'Changes to this policy',
      paragraphs: [
        'As Koma evolves, this Privacy Policy may be updated to reflect new features or integrations. Revisions take effect when published in an app update with an updated date at the top of this page. If you have privacy questions or concerns, please open an issue on Koma\'s GitHub repository.',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return Scaffold(
      backgroundColor: colors.background,
      body: KomaFrostedPageLayout(
        topBar: const AppTopBar(
          title: 'Privacy policy',
          plainBack: true,
          showDownloads: false,
        ),
        bodyBuilder: (context, topInset) => SingleChildScrollView(
          clipBehavior: Clip.none,
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            20,
            topInset + 10,
            20,
            MediaQuery.paddingOf(context).bottom + 36,
          ),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 14),
                      child: Text(
                        'Last updated: December 3, 2026',
                        style: context.komaText.meta,
                      ),
                    ),
                    for (var i = 0; i < _sections.length; i++) ...[
                      KomaGlassCard(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _sections[i].title,
                              style: context.komaText.subtitle,
                            ),
                            const SizedBox(height: 10),
                            for (var p = 0;
                                p < _sections[i].paragraphs.length;
                                p++) ...[
                              if (p > 0) const SizedBox(height: 10),
                              Text(
                                _sections[i].paragraphs[p],
                                style: context.komaText.body.copyWith(
                                  color: colors.textMuted,
                                  height: 1.55,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (i < _sections.length - 1) const SizedBox(height: 12),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}
