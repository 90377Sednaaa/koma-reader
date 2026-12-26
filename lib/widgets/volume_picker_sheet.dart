import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/chapter.dart';
import '../models/chapter_record.dart';
import '../models/chapter_view_options.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'glass/glass.dart';
import 'pressable.dart';

/// Dedicated bottom sheet for browsing and filtering chapters by Volume.
///
/// Volumes are always presented in clean ascending numerical order (`Vol. 1`,
/// `Vol. 2`, ...) regardless of raw scrape order or sort direction.
class VolumePickerSheet extends StatelessWidget {
  const VolumePickerSheet({
    super.key,
    required this.chapters,
    required this.completedChapterIds,
    this.chapterRecords = const {},
    this.selectedVolume,
    this.volumesOnly = false,
    required this.onSelectAll,
    required this.onSelectVolumesOnly,
    required this.onSelectVolume,
    this.onOpenChapter,
  });

  final List<Chapter> chapters;
  final Set<String> completedChapterIds;
  final Map<String, ChapterRecord> chapterRecords;
  final double? selectedVolume;
  final bool volumesOnly;
  final VoidCallback onSelectAll;
  final VoidCallback onSelectVolumesOnly;
  final ValueChanged<double> onSelectVolume;
  final ValueChanged<Chapter>? onOpenChapter;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final grouped = chaptersByVolume(chapters);
    final volumes = grouped.keys.toList();
    final totalChapters = chapters.length;
    final volumeChapterCount =
        grouped.values.fold<int>(0, (sum, list) => sum + list.length);
    final hasMixedNonVolume = volumeChapterCount < totalChapters;

    final unreadVolumeChapters = grouped.values.fold<int>(
      0,
      (sum, list) =>
          sum + list.where((c) => !completedChapterIds.contains(c.id)).length,
    );

    final summaryText = unreadVolumeChapters == 0
        ? '${volumes.length} ${volumes.length == 1 ? 'volume' : 'volumes'} · All read'
        : '${volumes.length} ${volumes.length == 1 ? 'volume' : 'volumes'} · $unreadVolumeChapters unread';

    // Total selectable cards: All + optional Volumes-only + each Volume.
    final itemCount = 1 + (hasMixedNonVolume ? 1 : 0) + volumes.length;

    return KomaGlassSheet(
      title: 'Volumes',
      maxHeight: MediaQuery.sizeOf(context).height * 0.80,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const rowExtent = 74.0;
          const headerHeight = 28.0;
          final cap = constraints.maxHeight.isFinite
              ? math.min(constraints.maxHeight, 480.0)
              : 480.0;
          final listHeight =
              math.min(itemCount * rowExtent + 24.0, math.max(120.0, cap - headerHeight));

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Text(
                  summaryText,
                  style: context.komaText.bodySmall.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ),
              SizedBox(
                height: listHeight,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 20),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    _VolumeOptionCard(
                      key: const ValueKey('volume_sheet_all'),
                      badgeIcon: Icons.format_list_bulleted_rounded,
                      title: 'All chapters',
                      subtitle:
                          '$totalChapters ${totalChapters == 1 ? 'entry' : 'entries'}',
                      selected: selectedVolume == null && !volumesOnly,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onSelectAll();
                        Navigator.of(context).pop();
                      },
                    ),
                    if (hasMixedNonVolume)
                      _VolumeOptionCard(
                        key: const ValueKey('volume_sheet_volumes_only'),
                        badgeIcon: Icons.menu_book_rounded,
                        title: 'All volumes',
                        subtitle:
                            '$volumeChapterCount ${volumeChapterCount == 1 ? 'volume entry' : 'volume entries'}',
                        selected: selectedVolume == null && volumesOnly,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onSelectVolumesOnly();
                          Navigator.of(context).pop();
                        },
                      ),
                    for (final vol in volumes)
                      _buildVolumeRow(
                        context,
                        vol: vol,
                        entries: grouped[vol]!,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildVolumeRow(
    BuildContext context, {
    required double vol,
    required List<Chapter> entries,
  }) {
    final colors = context.komaColors;
    final volLabel = Chapter.formatNumber(vol);
    final isSelected = selectedVolume == vol;
    final unreadCount =
        entries.where((c) => !completedChapterIds.contains(c.id)).length;
    final allRead = unreadCount == 0;

    final String subtitle;
    final Chapter? singleChapter = entries.length == 1 ? entries.first : null;
    if (singleChapter != null) {
      final isRead = completedChapterIds.contains(singleChapter.id);
      final record = chapterRecords[singleChapter.id];
      final unique = uniqueChapterTitle(singleChapter);
      final statusPart = isRead
          ? 'Read'
          : (record != null && record.lastPageRead > 0)
              ? 'Page ${record.lastPageRead + 1}'
              : 'Unread';
      subtitle = unique != null ? '$unique · $statusPart' : statusPart;
    } else {
      final positiveNums = entries
          .map((c) => c.number)
          .where((n) => n > 0)
          .toList()
        ..sort();
      final rangePart = positiveNums.length >= 2
          ? 'Ch. ${Chapter.formatNumber(positiveNums.first)}–${Chapter.formatNumber(positiveNums.last)}'
          : '${entries.length} chapters';
      final readPart = allRead ? 'All read' : '$unreadCount unread';
      subtitle = '$rangePart · $readPart';
    }

    return _VolumeOptionCard(
      key: ValueKey('volume_sheet_item_$volLabel'),
      badgeText: volLabel,
      title: 'Volume $volLabel',
      subtitle: subtitle,
      selected: isSelected,
      dimmed: allRead && !isSelected,
      trailing: singleChapter != null && onOpenChapter != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isSelected)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: colors.primary,
                    ),
                  ),
                IconButton(
                  key: ValueKey('volume_sheet_play_$volLabel'),
                  tooltip: 'Read Volume $volLabel',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: colors.textPrimary,
                  ),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(context).pop();
                    onOpenChapter!(singleChapter);
                  },
                ),
              ],
            )
          : null,
      onTap: () {
        HapticFeedback.selectionClick();
        onSelectVolume(vol);
        Navigator.of(context).pop();
      },
    );
  }
}

class _VolumeOptionCard extends StatelessWidget {
  const _VolumeOptionCard({
    super.key,
    this.badgeText,
    this.badgeIcon,
    required this.title,
    required this.subtitle,
    required this.selected,
    this.dimmed = false,
    this.trailing,
    required this.onTap,
  });

  final String? badgeText;
  final IconData? badgeIcon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool dimmed;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PressableScale(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? colors.primary.withValues(alpha: 0.14)
                : colors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? colors.primary
                  : context.komaHairline(
                      Colors.white.withValues(alpha: 0.06),
                    ),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: selected ? colors.primary : colors.surfaceHigh,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: badgeIcon != null
                    ? Icon(
                        badgeIcon,
                        size: 17,
                        color: selected ? colors.onPrimary : colors.textPrimary,
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            badgeText ?? '',
                            style: context.komaText.label.copyWith(
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? colors.onPrimary
                                  : (dimmed
                                      ? colors.textMuted
                                      : colors.textPrimary),
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.bodyStrong.copyWith(
                        fontWeight: FontWeight.w600,
                        color: selected
                            ? colors.primary
                            : (dimmed
                                ? colors.textMuted
                                : colors.textPrimary),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.meta.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null)
                trailing!
              else if (selected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: colors.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
