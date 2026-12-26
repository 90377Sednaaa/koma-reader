import 'package:material_ui/material_ui.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';

/// Step 1: Brand welcome, local-first pillars, and a fast-track backup
/// restore shortcut for users migrating from Mihon/Tachiyomi or another phone.
class OnboardingWelcomeStep extends StatelessWidget {
  const OnboardingWelcomeStep({
    super.key,
    required this.onRestoreBackup,
    this.restoredCount = 0,
    this.onJumpToLibrary,
  });

  final VoidCallback onRestoreBackup;
  final int restoredCount;
  final VoidCallback? onJumpToLibrary;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: hairline),
            ),
            clipBehavior: Clip.antiAlias,
            padding: const EdgeInsets.all(10),
            child: Image.asset(
              'assets/logo/Koma.png',
              fit: BoxFit.contain,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Welcome to Koma',
            style: context.komaText.display.copyWith(
              fontSize: 28,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Your manga, your library. Let’s take a few seconds to set up your theme, reading style, and sources.',
            style: context.komaText.body.copyWith(
              color: colors.textMuted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 24),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: hairline),
            ),
            padding: const EdgeInsets.all(18),
            child: const Column(
              children: [
                _ValueRow(
                  icon: Icons.lock_outline_rounded,
                  title: '100% local-first',
                  subtitle: 'Your library, reading history, and downloads stay on your device.',
                ),
                SizedBox(height: 16),
                _ValueRow(
                  icon: Icons.auto_stories_outlined,
                  title: 'Read offline or with extensions',
                  subtitle: 'Open local .cbz folders right away, or add your own Mihon repositories.',
                ),
                SizedBox(height: 16),
                _ValueRow(
                  icon: Icons.sync_rounded,
                  title: 'Multi-tracker progress sync',
                  subtitle: 'Connect AniList, MyAnimeList, Kitsu, and MangaUpdates together.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (restoredCount > 0) ...[
            Material(
              key: const Key('onboarding_restored_banner'),
              color: colors.surfaceHigh,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colors.primary.withValues(alpha: 0.45)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 20,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$restoredCount ${restoredCount == 1 ? 'title' : 'titles'} restored from backup',
                        style: context.komaText.bodyStrong,
                      ),
                    ),
                    if (onJumpToLibrary != null)
                      TextButton(
                        key: const Key('onboarding_jump_to_library'),
                        onPressed: onJumpToLibrary,
                        child: const Text('Open library'),
                      ),
                  ],
                ),
              ),
            ),
          ] else ...[
            Material(
              key: const Key('onboarding_welcome_restore_btn'),
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onRestoreBackup,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: colors.surfaceHigh,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.restore_rounded,
                          size: 20,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Restore from a .tachibk backup',
                              style: context.komaText.bodyStrong,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Bring over your library from Mihon or Koma',
                              style: context.komaText.meta.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: colors.surfaceHigh,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 18, color: colors.textPrimary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.komaText.bodyStrong),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textMuted,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
