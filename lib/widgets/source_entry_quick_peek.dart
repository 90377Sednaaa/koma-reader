import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/bookmark.dart';
import '../models/chapter.dart';
import '../models/detail_args.dart';
import '../providers/bookmark_provider.dart';
import '../providers/catalog_provider.dart';
import '../services/chapter_source.dart';
import '../services/metadata/manga_metadata_service.dart';
import '../services/scraped_http_client.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'cover_image.dart';
import 'glass/koma_glass_sheet.dart';
import 'pressable.dart';
import 'source_logo.dart';

/// Long-press preview: a glance at a title without leaving the rail.
///
/// The peek fetches `details` immediately (it is what makes the card worth
/// showing) and the chapter count once the sheet's entrance has settled, so a
/// dismissed long-press costs one request instead of two.
Future<void> showSourceEntryQuickPeek(
  BuildContext context, {
  required SourceEntry entry,
  String? heroTag,
}) {
  unawaited(HapticFeedback.mediumImpact());
  return showKomaGlassSheet<void>(
    context: context,
    builder: (_) => SourceEntryQuickPeekSheet(entry: entry, heroTag: heroTag),
  );
}

class SourceEntryQuickPeekSheet extends StatefulWidget {
  const SourceEntryQuickPeekSheet({
    super.key,
    required this.entry,
    this.heroTag,
  });

  final SourceEntry entry;
  final String? heroTag;

  @override
  State<SourceEntryQuickPeekSheet> createState() =>
      _SourceEntryQuickPeekSheetState();
}

class _SourceEntryQuickPeekSheetState extends State<SourceEntryQuickPeekSheet> {
  SourceEntry? _enriched;
  List<Chapter>? _chapters;
  VoidCallback? _cancelSettle;

  SourceEntry get _entry => _enriched ?? widget.entry;

  ChapterSource? get _source =>
      context.read<CatalogProvider>().sourceFor(widget.entry.sourceId);

  @override
  void initState() {
    super.initState();
    unawaited(_loadDetails());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Deferred until the sheet has finished sliding in: a peek that is
    // dismissed in the first 200ms should not have paid for a chapter list.
    _cancelSettle ??= whenSheetTransitionSettled(context, () {
      unawaited(_loadChapters());
    });
  }

  @override
  void dispose() {
    _cancelSettle?.call();
    super.dispose();
  }

  Future<void> _loadDetails() async {
    final source = _source;
    if (source == null) return;
    try {
      final enriched = await source.details(widget.entry);
      if (enriched.genres.isNotEmpty ||
          (enriched.format?.trim().isNotEmpty ?? false)) {
        unawaited(MangaMetadataService.instance.updateCached(enriched));
      }
      if (!mounted) return;
      setState(() => _enriched = enriched);
    } catch (_) {
      // The peek still shows the search payload; enrichment is a bonus.
    }
  }

  Future<void> _loadChapters() async {
    final source = _source;
    if (source == null) return;
    try {
      final chapters = await runWithScrapePriority(
        ScrapePriority.background,
        () => source.chapters(widget.entry),
      );
      if (!mounted) return;
      setState(() => _chapters = chapters);
    } catch (_) {
      // A failed count simply stays hidden.
    }
  }

  Future<void> _toggleSave() async {
    final source = _source;
    if (source == null) return;
    final bookmarks = context.read<BookmarkProvider>();
    final entry = _entry;
    unawaited(HapticFeedback.selectionClick());
    await bookmarks.toggleEntry(
      key: Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key),
      sourceId: entry.sourceId,
      sourceKey: entry.key,
      title: entry.title,
      coverUrl: entry.coverUrl,
    );
  }

  void _openDetails() {
    final navigator = Navigator.of(context);
    final entry = _entry;
    navigator.pop();
    navigator.pushNamed(
      '/detail',
      arguments: DetailArgs(entry: entry, heroTag: widget.heroTag),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final entry = _entry;
    final source = context.watch<CatalogProvider>().sourceFor(entry.sourceId);
    final bookmarks = context.watch<BookmarkProvider>();
    final saved = source != null &&
        bookmarks.items.containsKey(
          Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key),
        );
    final chapters = _chapters;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'QUICK PEEK',
                    style: context.komaText.eyebrow.copyWith(
                      letterSpacing: 1.6,
                      color: colors.textMuted.withValues(alpha: 0.72),
                    ),
                  ),
                ),
                PressableScale(
                  onTap: () => Navigator.of(context).pop(),
                  semanticLabel: 'Close',
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh.withValues(alpha: 0.55),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: colors.textMuted.withValues(alpha: 0.85),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PeekCover(url: entry.coverUrl),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.title.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          SourceLogo(sourceId: entry.sourceId, size: 14),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              (source?.name ?? entry.sourceId).toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.eyebrow.copyWith(
                                letterSpacing: 1.0,
                                fontSize: 9.5,
                                color:
                                    colors.textMuted.withValues(alpha: 0.8),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _PeekMeta(
                        status: entry.status,
                        chapterCount: chapters?.length,
                      ),
                      if (entry.genres.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _GenreRow(genres: entry.genres),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (entry.description?.trim().isNotEmpty == true) ...[
              const SizedBox(height: 16),
              Text(
                entry.description!.trim(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textMuted.withValues(alpha: 0.92),
                  height: 1.5,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                _SaveButton(saved: saved, onTap: _toggleSave),
                const SizedBox(width: 10),
                Expanded(
                  child: _OpenDetailsButton(onTap: _openDetails),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PeekCover extends StatelessWidget {
  const _PeekCover({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.32),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: CoverImage(
        url: url,
        width: 92,
        height: 130,
        borderRadius: 13,
      ),
    );
  }
}

class _PeekMeta extends StatelessWidget {
  const _PeekMeta({required this.status, required this.chapterCount});

  final String? status;
  final int? chapterCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final parts = <Widget>[];
    if (status != null && status!.trim().isNotEmpty) {
      parts.add(Text(
        status!.trim(),
        style: context.komaText.meta.copyWith(
          color: colors.textMuted.withValues(alpha: 0.9),
        ),
      ));
    }
    if (chapterCount != null) {
      if (parts.isNotEmpty) parts.add(const _MetaDot());
      parts.add(Text(
        chapterCount == 1 ? '1 chapter' : '$chapterCount chapters',
        style: context.komaText.meta.copyWith(
          color: colors.textMuted.withValues(alpha: 0.9),
        ),
      ));
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    return Row(children: parts);
  }
}

class _MetaDot extends StatelessWidget {
  const _MetaDot();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: Container(
        width: 3,
        height: 3,
        decoration: BoxDecoration(
          color: context.komaColors.textMuted.withValues(alpha: 0.55),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _GenreRow extends StatelessWidget {
  const _GenreRow({required this.genres});

  static const int _maxVisible = 3;

  final List<String> genres;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final visible = genres.take(_maxVisible).toList();
    final overflow = genres.length - visible.length;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final genre in visible)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: colors.surfaceHigh.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: context.komaHairline(
                  Colors.white.withValues(alpha: 0.06),
                ),
              ),
            ),
            child: Text(
              genre,
              style: context.komaText.meta.copyWith(
                fontSize: 10.5,
                color: colors.textMuted.withValues(alpha: 0.95),
              ),
            ),
          ),
        if (overflow > 0)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 2),
            child: Text(
              '+$overflow',
              style: context.komaText.meta.copyWith(
                fontSize: 10.5,
                color: colors.textMuted.withValues(alpha: 0.65),
              ),
            ),
          ),
      ],
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.saved, required this.onTap});

  final bool saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return PressableScale(
      onTap: onTap,
      semanticLabel: saved ? 'Remove from library' : 'Save to library',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: saved
              ? colors.primary.withValues(alpha: 0.14)
              : colors.surfaceHigh.withValues(alpha: 0.5),
          shape: BoxShape.circle,
          border: Border.all(
            color: saved
                ? colors.primary.withValues(alpha: 0.45)
                : context.komaHairline(
                    Colors.white.withValues(alpha: 0.07),
                  ),
          ),
        ),
        child: Icon(
          saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          size: 20,
          color: saved ? colors.primary : colors.textMuted,
        ),
      ),
    );
  }
}

class _OpenDetailsButton extends StatelessWidget {
  const _OpenDetailsButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return PressableScale(
      onTap: onTap,
      pressedScale: 0.985,
      semanticLabel: 'Open details',
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: colors.primary.withValues(alpha: 0.28),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Open details',
              style: context.komaText.button.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 0.1,
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.arrow_forward_rounded,
              size: 16,
              color: colors.onPrimary,
            ),
          ],
        ),
      ),
    );
  }
}
