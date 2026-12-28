import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../providers/bookmark_provider.dart';
import '../providers/catalog_provider.dart';
import '../screens/profile/download_queue_screen.dart';
import '../services/cbz_packager.dart';
import '../services/download_service.dart';
import '../services/download_store.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'cover_image.dart';
import 'glass/glass.dart';
import 'koma_snackbar.dart';

String formatDownloadBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    final kb = bytes / 1024;
    return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  }
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

/// Displays all downloaded manga titles with their chapters and disk usage.
/// Users can tap any downloaded manga to open its details and read offline,
/// or delete downloaded titles.
Future<void> showDownloadedMangaSheet(BuildContext context) {
  return showKomaSheetModal<void>(
    context: context,
    builder: (sheetContext) => const DownloadedMangaSheet(),
  );
}

class DownloadedMangaSheet extends StatelessWidget {
  const DownloadedMangaSheet({super.key});

  Future<void> _exportTitleAsCbz(
    BuildContext context,
    DownloadService downloads,
    String key,
    String title,
  ) async {
    final store = downloads.store;
    final chapters = store.chaptersFor(key);
    final root = downloads.resolvedRoot;
    if (chapters.isEmpty || root == null) return;

    showKomaSnackbar(
      context,
      message: 'Packaging ${chapters.length} chapter${chapters.length == 1 ? '' : 's'} as .cbz...',
    );

    try {
      final tempDir = await getTemporaryDirectory();
      final exportDir = Directory(
        p.join(tempDir.path, 'koma_cbz_export_${DateTime.now().millisecondsSinceEpoch}'),
      );
      await exportDir.create(recursive: true);

      final exportedFiles = <XFile>[];
      final keyDir = DownloadStore.sanitize(key);
      final safeSeries = DownloadStore.sanitize(title);

      for (final ch in chapters) {
        final chDir = Directory(
          p.join(root.path, keyDir, DownloadStore.sanitize(ch.id)),
        );
        if (!await chDir.exists()) continue;
        final entities = await chDir.list().toList();
        final pageFiles = entities
            .whereType<File>()
            .where((f) => CbzPackager.isImageFileName(f.path))
            .toList()
          ..sort((a, b) => CbzPackager.compareNatural(
                p.basename(a.path),
                p.basename(b.path),
              ));
        if (pageFiles.isEmpty) continue;
        final chLabel = DownloadStore.sanitize(ch.label);
        final outFile = File(p.join(exportDir.path, '${safeSeries}_$chLabel.cbz'));
        await CbzPackager.packageChapterAsCbz(
          pageFiles: pageFiles,
          outputCbz: outFile,
          metadata: ComicInfoMetadata(
            series: title,
            title: ch.title ?? ch.label,
            number: ch.number > 0 ? '${ch.number}' : null,
            pageCount: pageFiles.length,
          ),
        );
        exportedFiles.add(XFile(outFile.path));
      }

      if (exportedFiles.isEmpty) {
        if (context.mounted) {
          showKomaSnackbar(context, message: 'No downloaded pages found to export.');
        }
        return;
      }

      await SharePlus.instance.share(
        ShareParams(
          files: exportedFiles,
          subject: '$title (.cbz)',
        ),
      );
    } catch (_) {
      if (context.mounted) {
        showKomaSnackbar(context, message: 'Could not export .cbz archive.');
      }
    }
  }

  Future<void> _confirmDeleteTitle(
    BuildContext context,
    DownloadService downloads,
    String key,
    String title,
  ) async {
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Delete downloads?',
      content: Text(
        'Remove all downloaded chapters for "$title"?',
        style: context.komaText.body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel',
              style: TextStyle(color: context.komaColors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          child: const Text('Delete'),
        ),
      ],
    );
    if (confirmed == true) {
      await downloads.deleteTitle(key);
    }
  }

  Future<void> _confirmClearAll(
    BuildContext context,
    DownloadService downloads,
  ) async {
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Delete all downloads?',
      content: Text(
        'Every downloaded chapter on this device will be removed.',
        style: context.komaText.body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel',
              style: TextStyle(color: context.komaColors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          child: const Text('Delete all'),
        ),
      ],
    );
    if (confirmed == true) {
      await downloads.clearAll();
      if (context.mounted) {
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final downloads = context.watch<DownloadService?>();

    if (downloads == null) {
      return const SizedBox.shrink();
    }

    final store = downloads.store;
    final titleEntries = store.titles.entries
        .where((e) => store.chapterCount(e.key) > 0)
        .toList();

    final subtitle = titleEntries.isEmpty
        ? 'No downloaded manga'
        : '${store.totalChapterCount} chapter${store.totalChapterCount == 1 ? '' : 's'} \u2022 ${formatDownloadBytes(store.totalBytes)}';

    return KomaGlassSheet(
      title: 'Downloaded manga',
      subtitle: subtitle,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      footer: titleEntries.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 13,
                        ),
                      ),
                      onPressed: () {
                        final nav = Navigator.of(context);
                        nav.pop();
                        nav.push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const DownloadQueueScreen(initialTab: 1),
                          ),
                        );
                      },
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Manage storage',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 13,
                        ),
                      ),
                      onPressed: () => _confirmClearAll(context, downloads),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Clear all downloads',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
      child: titleEntries.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.download_done_rounded,
                      size: 48,
                      color: colors.textMuted.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No downloaded manga',
                      style: context.komaText.subtitle,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Downloaded chapters will appear here for offline reading.',
                      textAlign: TextAlign.center,
                      style: context.komaText.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                const rowExtent = 86.0;
                final maxH = constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : 420.0;
                final height =
                    math.min(titleEntries.length * rowExtent + 16.0, maxH);
                return SizedBox(
                  height: height,
                  child: ListView.builder(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemExtent: rowExtent,
                    itemCount: titleEntries.length,
                    itemBuilder: (itemContext, index) {
                      final item = titleEntries[index];
                      final key = item.key;
                      final raw = item.value;
                      final title = raw['title'] as String? ?? 'Untitled';
                      final rawCoverUrl = (raw['coverUrl'] as String? ?? '').trim();
                      final sourceId = (raw['sourceId'] as String? ?? '').trim();
                      BookmarkProvider? bookmarks;
                      try {
                        bookmarks = itemContext.read<BookmarkProvider?>();
                      } catch (_) {}
                      CatalogProvider? catalog;
                      try {
                        catalog = itemContext.read<CatalogProvider?>();
                      } catch (_) {}
                      final coverUrl = rawCoverUrl.isNotEmpty
                          ? rawCoverUrl
                          : ((bookmarks?.items[key]?.coverUrl ??
                                  bookmarks?.progressFor(key)?.coverUrl ??
                                  store.metadataFor(key)?.coverUrl ??
                                  '')
                              .trim());
                      final effectiveSourceId = sourceId.isNotEmpty
                          ? sourceId
                          : ((bookmarks?.items[key]?.sourceId ?? '').trim());
                      final source = effectiveSourceId.isNotEmpty
                          ? (downloads.sourceFor(effectiveSourceId) ??
                              catalog?.sourceFor(effectiveSourceId))
                          : null;
                      final headers = source?.imageHeaders;
                      final chaptersCount = store.chapterCount(key);
                      final bytes = store.bytesFor(key);

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Material(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              final entry = store.sourceEntryFor(key);
                              if (entry != null) {
                                Navigator.pop(context);
                                Navigator.of(context)
                                    .pushNamed('/detail', arguments: entry);
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(
                                children: [
                                  CoverImage(
                                    url: coverUrl,
                                    nativeSourceId: mihonNativeSourceIdFrom(
                                      effectiveSourceId,
                                    ),
                                    httpHeaders:
                                        headers != null && headers.isNotEmpty
                                            ? headers
                                            : null,
                                    width: 44,
                                    height: 60,
                                    borderRadius: 8,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.komaText.bodyStrong,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '$chaptersCount chapter${chaptersCount == 1 ? '' : 's'} \u2022 ${formatDownloadBytes(bytes)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.komaText.meta,
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      Icons.archive_outlined,
                                      size: 20,
                                      color: colors.textMuted,
                                    ),
                                    tooltip: 'Export as .cbz',
                                    onPressed: () => unawaited(_exportTitleAsCbz(
                                      context,
                                      downloads,
                                      key,
                                      title,
                                    )),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 20,
                                      color: AppColors.danger,
                                    ),
                                    tooltip: 'Delete downloads',
                                    onPressed: () => unawaited(_confirmDeleteTitle(
                                      context,
                                      downloads,
                                      key,
                                      title,
                                    )),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
    );
  }
}
