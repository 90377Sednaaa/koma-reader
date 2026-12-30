import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/bookmark_source_entry.dart';
import '../../services/chapter_source.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/update_error_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/koma_snackbar.dart';
import '../detail/series_webview_screen.dart';
import '../migration/migration_sheet.dart';

/// Displays persistent library update check errors grouped by error type,
/// with Retry, Open WebView, Migrate, swipe-to-dismiss, and Clear all.
class UpdateErrorsScreen extends StatelessWidget {
  const UpdateErrorsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final updates = context.watch<UpdatesProvider>();
    final errors = updates.persistentErrors;

    final grouped = <String, List<UpdateErrorEntry>>{};
    for (final entry in errors) {
      grouped.putIfAbsent(entry.errorType, () => <UpdateErrorEntry>[]).add(entry);
    }
    final groupKeys = grouped.keys.toList()..sort();

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.background,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          'Update errors',
          style: context.komaText.title.copyWith(fontWeight: FontWeight.w700),
        ),
        actions: [
          if (errors.isNotEmpty)
            TextButton(
              onPressed: () => unawaited(updates.clearAllErrors()),
              child: const Text(
                'Clear all',
                style: TextStyle(color: AppColors.danger),
              ),
            ),
        ],
      ),
      body: errors.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 48,
                      color: colors.textMuted,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No update errors',
                      style: context.komaText.subtitle.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Failed library update checks will appear here for retry or migration.',
                      textAlign: TextAlign.center,
                      style: context.komaText.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                for (final type in groupKeys) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                    child: Text(
                      '$type (${grouped[type]!.length})',
                      style: context.komaText.eyebrow.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  for (final err in grouped[type]!)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Dismissible(
                        key: ValueKey('update_error_${err.bookmarkKey}'),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          decoration: BoxDecoration(
                            color: AppColors.danger.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: AppColors.danger,
                          ),
                        ),
                        onDismissed: (_) =>
                            unawaited(updates.dismissError(err.bookmarkKey)),
                        child: _UpdateErrorTile(
                          entry: err,
                          onRetry: () => _retryEntry(context, err),
                        ),
                      ),
                    ),
                ],
              ],
            ),
    );
  }

  Future<void> _retryEntry(BuildContext context, UpdateErrorEntry entry) async {
    final bookmarks = context.read<BookmarkProvider?>();
    final catalog = context.read<CatalogProvider?>();
    final updates = context.read<UpdatesProvider>();
    final bookmark = bookmarks?.forKey(entry.bookmarkKey);
    if (bookmark == null) {
      await updates.dismissError(entry.bookmarkKey);
      if (!context.mounted) return;
      showKomaSnackbar(
        context,
        message: 'Removed stale error for ${entry.title}',
      );
      return;
    }
    if (catalog == null) return;
    if (bookmark.sourceId.startsWith('mihon_') &&
        catalog.sourceFor(bookmark.sourceId) == null) {
      final extService = MihonExtensionService.instance;
      if (!extService.isInitialized) {
        try {
          await extService.initialize();
        } catch (_) {}
      }
      await catalog.waitForExtensionSync();
    }
    final resolved = catalog.sourceFor(bookmark.sourceId);
    final ordered = catalog.orderedSources;
    final sources = resolved != null && !ordered.any((s) => s.id == resolved.id)
        ? <ChapterSource>[resolved, ...ordered]
        : ordered;
    final ok = await updates.retryError(bookmark, sources);
    if (!context.mounted) return;
    showKomaSnackbar(
      context,
      message: ok ? 'Updated ${entry.title}' : 'Retry failed for ${entry.title}',
    );
  }
}

class _UpdateErrorTile extends StatefulWidget {
  const _UpdateErrorTile({
    required this.entry,
    required this.onRetry,
  });

  final UpdateErrorEntry entry;
  final Future<void> Function() onRetry;

  @override
  State<_UpdateErrorTile> createState() => _UpdateErrorTileState();
}

class _UpdateErrorTileState extends State<_UpdateErrorTile> {
  bool _retrying = false;

  Future<void> _handleRetry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) {
        setState(() => _retrying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final colors = context.komaColors;
    final webUrl = entry.sourceKey.startsWith('http') ? entry.sourceKey : null;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CoverImage(
                  url: entry.coverUrl,
                  nativeSourceId: mihonNativeSourceIdFrom(entry.sourceId),
                  width: 42,
                  height: 58,
                  borderRadius: 8,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.bodyStrong,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        entry.errorMessage,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.bodySmall.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _retrying ? null : _handleRetry,
                  icon: _retrying
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.textMuted,
                          ),
                        )
                      : Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: colors.textPrimary,
                        ),
                  label: Text(
                    _retrying ? 'Retrying...' : 'Retry',
                    style: TextStyle(
                      color: _retrying ? colors.textMuted : colors.textPrimary,
                    ),
                  ),
                ),
                if (webUrl != null)
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SeriesWebViewScreen(
                            url: Uri.parse(webUrl),
                            title: entry.title,
                          ),
                        ),
                      );
                    },
                    icon: Icon(
                      Icons.public_rounded,
                      size: 16,
                      color: colors.textMuted,
                    ),
                    label: Text(
                      'WebView',
                      style: TextStyle(color: colors.textMuted),
                    ),
                  ),
                TextButton.icon(
                  onPressed: () {
                    final bookmarks = context.read<BookmarkProvider?>();
                    final bookmark = bookmarks?.forKey(entry.bookmarkKey) ??
                        Bookmark(
                          key: entry.bookmarkKey,
                          title: entry.title,
                          coverUrl: entry.coverUrl,
                          sourceId: entry.sourceId,
                          sourceKey: entry.sourceKey,
                        );
                    showMigrationSheet(
                      context: context,
                      items: [
                        MigrationTargetItem(
                          originEntry: sourceEntryFromBookmark(bookmark) ??
                              SourceEntry(
                                sourceId: entry.sourceId,
                                key: entry.sourceKey,
                                title: entry.title,
                                coverUrl: entry.coverUrl,
                              ),
                          originBookmark: bookmark,
                        ),
                      ],
                    );
                  },
                  icon: Icon(
                    Icons.swap_horiz_rounded,
                    size: 16,
                    color: colors.textMuted,
                  ),
                  label: Text(
                    'Migrate',
                    style: TextStyle(color: colors.textMuted),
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
