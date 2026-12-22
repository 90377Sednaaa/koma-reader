import 'package:material_ui/material_ui.dart';

import '../screens/extensions/extensions_screen.dart';
import '../screens/profile/local_manga_screen.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'glass/glass.dart';
import 'pressable.dart';

/// First-run empty-catalog onboarding card shown on Home and Search when no
/// remote community extensions are installed yet.
///
/// Leads with Koma's standalone offline capability ([LocalMangaScreen]) first,
/// followed by adding a user-chosen extension repository ([ExtensionsScreen]).
class StandaloneOnboardingCard extends StatelessWidget {
  const StandaloneOnboardingCard({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: KomaGlassCard(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: colors.surfaceHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.auto_stories_outlined,
                    size: 22,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ready to read',
                        style: context.komaText.subtitle,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Koma ships with no built-in online sources.',
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Open your own .cbz archives or image folders offline right away, '
              'or add an extension repository in Extensions to browse remote catalogs.',
              style: context.komaText.bodySmall.copyWith(
                color: colors.textMuted,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: PressableScale(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LocalMangaScreen(),
                  ),
                ),
                child: Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.folder_open_rounded,
                        size: 18,
                        color: colors.onPrimary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Open Local Manga',
                        style: context.komaText.button.copyWith(
                          color: colors.onPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: PressableScale(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ExtensionsScreen(),
                  ),
                ),
                child: Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: colors.surfaceHigh,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.extension_outlined,
                        size: 18,
                        color: colors.textPrimary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Add Extension Repository',
                        style: context.komaText.button.copyWith(
                          color: colors.textPrimary,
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
    );
  }
}
