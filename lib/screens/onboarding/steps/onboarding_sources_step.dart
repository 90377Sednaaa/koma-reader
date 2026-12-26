import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../providers/bookmark_provider.dart';
import '../../../services/mihon/mihon_extension_service.dart';
import '../../../services/mihon/mihon_repo_url.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../../widgets/glass/glass.dart';
import '../../extensions/extensions_screen.dart';
import '../../profile/local_manga_screen.dart';

/// Step 4: Local-first sources & backup setup.
///
/// Strictly respects Koma's public-build policy: zero bundled online sources
/// and zero default third-party repository URLs.
class OnboardingSourcesStep extends StatelessWidget {
  const OnboardingSourcesStep({
    super.key,
    required this.onRestoreBackup,
  });

  final VoidCallback onRestoreBackup;

  Future<void> _showAddRepoDialog(BuildContext context) async {
    final controller = TextEditingController();
    String? inputError;
    final service = MihonExtensionService.instance;
    try {
      await showKomaGlassDialog<void>(
        context: context,
        title: 'Add extension repository',
        content: StatefulBuilder(
          builder: (ctx, setDialogState) {
            final colors = ctx.komaColors;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Paste a Mihon-compatible repository index URL (ending in index.min.json or index.pb).',
                  style: ctx.komaText.bodySmall.copyWith(
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('onboarding_repo_url_field'),
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  style: TextStyle(color: colors.textPrimary, fontSize: 13.5),
                  onChanged: (_) {
                    if (inputError != null) {
                      setDialogState(() => inputError = null);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: 'https://.../index.min.json',
                    hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
                    isDense: true,
                    filled: true,
                    fillColor: colors.surfaceHigh,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: inputError != null
                            ? AppColors.danger
                            : ctx.komaHairline(
                                Colors.white.withValues(alpha: 0.12),
                              ),
                      ),
                    ),
                  ),
                ),
                if (inputError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    inputError!,
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(
                        'Cancel',
                        style: TextStyle(color: colors.textMuted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('onboarding_repo_add_confirm'),
                      onPressed: () async {
                        final url = controller.text.trim();
                        if (url.isEmpty || normalizeRepoUrl(url) == null) {
                          setDialogState(
                            () => inputError =
                                'Enter a valid http(s) repository URL.',
                          );
                          return;
                        }
                        final added = await service.addRepository(url);
                        if (!ctx.mounted) return;
                        if (!added) {
                          setDialogState(
                            () => inputError =
                                'That repository is already added.',
                          );
                          return;
                        }
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        actions: const [],
      );
    } finally {
      controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));
    final bookmarkCount = context.select<BookmarkProvider, int>(
      (b) => b.all.length,
    );

    return ListenableBuilder(
      listenable: MihonExtensionService.instance,
      builder: (context, _) {
        final extService = MihonExtensionService.instance;
        final repoCount = extService.repositories.length;
        final installedCount = extService.installed.length;

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Add your manga',
                style: context.komaText.display.copyWith(
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Koma ships with zero built-in online sources. Read offline files right away, add your own extension repo, or restore a backup.',
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textMuted,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              _SourceActionCard(
                key: const Key('onboarding_source_local'),
                icon: Icons.folder_open_rounded,
                title: 'Local Manga',
                subtitle: 'Read .cbz, .zip archives and image folders offline',
                actionLabel: 'Open',
                hairline: hairline,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LocalMangaScreen(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _SourceActionCard(
                key: const Key('onboarding_source_extensions'),
                icon: Icons.extension_outlined,
                title: 'Extension repositories',
                subtitle: repoCount > 0
                    ? '$repoCount ${repoCount == 1 ? 'repository' : 'repositories'} added'
                        '${installedCount > 0 ? ' · $installedCount installed' : ''}'
                    : 'Paste a Mihon extension repo URL to browse remote sources',
                statusBadge: repoCount > 0 ? '$repoCount added' : null,
                actionLabel: repoCount > 0 ? 'Browse' : 'Add repo',
                secondaryActionLabel: repoCount > 0 ? 'Add URL' : null,
                hairline: hairline,
                onTap: repoCount > 0
                    ? () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ExtensionsScreen(),
                          ),
                        )
                    : () => _showAddRepoDialog(context),
                onSecondaryTap: repoCount > 0
                    ? () => _showAddRepoDialog(context)
                    : null,
              ),
              const SizedBox(height: 12),
              _SourceActionCard(
                key: const Key('onboarding_source_backup'),
                icon: Icons.restore_rounded,
                title: 'Restore .tachibk backup',
                subtitle: bookmarkCount > 0
                    ? '$bookmarkCount ${bookmarkCount == 1 ? 'title' : 'titles'} currently in your library'
                    : 'Import library, progress, categories, and tracker links',
                statusBadge: bookmarkCount > 0 ? '$bookmarkCount titles' : null,
                actionLabel: 'Restore',
                hairline: hairline,
                onTap: onRestoreBackup,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SourceActionCard extends StatelessWidget {
  const _SourceActionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.hairline,
    required this.onTap,
    this.statusBadge,
    this.secondaryActionLabel,
    this.onSecondaryTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final Color hairline;
  final VoidCallback onTap;
  final String? statusBadge;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: statusBadge != null
              ? colors.primary.withValues(alpha: 0.45)
              : hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, size: 20, color: colors.textPrimary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.bodyStrong,
                              ),
                            ),
                            if (statusBadge != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surfaceHigh,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  statusBadge!,
                                  style: TextStyle(
                                    color: colors.primary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.komaText.meta.copyWith(
                            color: colors.textMuted,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (secondaryActionLabel != null &&
                      onSecondaryTap != null) ...[
                    TextButton(
                      onPressed: onSecondaryTap,
                      child: Text(
                        secondaryActionLabel!,
                        style: TextStyle(color: colors.textMuted),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(84, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: hairline),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: onTap,
                    child: Text(actionLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
