import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/chapter.dart';
import '../services/chapter_pages.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'glass/glass.dart';
import 'pressable.dart';

/// Interactive modal sheet allowing users to jump directly to a chapter page.
class ChapterPagePickerSheet extends StatefulWidget {
  const ChapterPagePickerSheet({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.chapters,
    required this.onPageSelected,
    this.pageSize = chapterPageSize,
    this.ascending = false,
  });

  final int currentPage;
  final int totalPages;
  final List<Chapter> chapters;
  final ValueChanged<int> onPageSelected;
  final int pageSize;
  final bool ascending;

  @override
  State<ChapterPagePickerSheet> createState() => _ChapterPagePickerSheetState();
}

class _ChapterPagePickerSheetState extends State<ChapterPagePickerSheet> {
  late List<String> _ranges;

  @override
  void initState() {
    super.initState();
    _ranges = _computeRanges();
  }

  @override
  void didUpdateWidget(covariant ChapterPagePickerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chapters != widget.chapters ||
        oldWidget.totalPages != widget.totalPages ||
        oldWidget.pageSize != widget.pageSize ||
        oldWidget.ascending != widget.ascending) {
      _ranges = _computeRanges();
    }
  }

  List<String> _computeRanges() => List<String>.generate(
        widget.totalPages,
        (i) {
          final page = i + 1;
          if (!widget.ascending) {
            return chapterRangeLabel(
              chapters: widget.chapters,
              page: page,
              pageSize: widget.pageSize,
            );
          }
          final slice = sliceChapterPage(
            chapters: widget.chapters,
            page: page,
            pageSize: widget.pageSize,
          );
          if (slice.isEmpty) return '';
          return chapterRangeLabel(
            chapters: slice,
            page: 1,
            pageSize: widget.pageSize,
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return KomaGlassSheet(
      title: 'Jump to Page',
      maxHeight: MediaQuery.sizeOf(context).height * 0.80,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const rowExtent = 74.0;
          final cap = constraints.maxHeight.isFinite
              ? math.min(constraints.maxHeight, 420.0)
              : 420.0;
          final height = math.min(widget.totalPages * rowExtent + 20.0, cap);
          return SizedBox(
            height: height,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              itemExtent: rowExtent,
              itemCount: widget.totalPages,
              itemBuilder: (context, index) {
                final page = index + 1;
                final isCurrent = page == widget.currentPage;
                final range = _ranges[index];

                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PressableScale(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onPageSelected(page);
                      Navigator.of(context).pop();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? colors.primary.withValues(alpha: 0.15)
                            : colors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isCurrent
                              ? colors.primary
                              : context.komaHairline(
                                  Colors.white.withValues(alpha: 0.05),
                                ),
                          width: isCurrent ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: isCurrent
                                  ? colors.primary
                                  : colors.surfaceHigh,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '$page',
                              style: context.komaText.label.copyWith(
                                fontWeight: FontWeight.w800,
                                color: isCurrent
                                    ? colors.onPrimary
                                    : colors.textPrimary,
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
                                  'Page $page',
                                  style: context.komaText.bodyStrong.copyWith(
                                    fontWeight: isCurrent
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: isCurrent
                                        ? colors.primary
                                        : colors.textPrimary,
                                  ),
                                ),
                                if (range.isNotEmpty)
                                  Text(
                                    'Chapters: $range',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.komaText.meta,
                                  ),
                              ],
                            ),
                          ),
                          if (isCurrent)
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
              },
            ),
          );
        },
      ),
    );
  }
}
