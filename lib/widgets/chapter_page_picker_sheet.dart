import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/chapter.dart';
import '../services/chapter_pages.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'glass/glass.dart';
import 'pressable.dart';

/// Interactive modal sheet allowing users to jump directly to a chapter page
/// or calculate the page for a specific chapter number.
class ChapterPagePickerSheet extends StatefulWidget {
  const ChapterPagePickerSheet({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.chapters,
    required this.onPageSelected,
    this.pageSize = chapterPageSize,
  });

  final int currentPage;
  final int totalPages;
  final List<Chapter> chapters;
  final ValueChanged<int> onPageSelected;
  final int pageSize;

  @override
  State<ChapterPagePickerSheet> createState() => _ChapterPagePickerSheetState();
}

class _ChapterPagePickerSheetState extends State<ChapterPagePickerSheet> {
  final TextEditingController _chapterInput = TextEditingController();
  String? _inputError;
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
        oldWidget.pageSize != widget.pageSize) {
      _ranges = _computeRanges();
    }
  }

  List<String> _computeRanges() => List<String>.generate(
        widget.totalPages,
        (i) => chapterRangeLabel(
          chapters: widget.chapters,
          page: i + 1,
          pageSize: widget.pageSize,
        ),
      );

  @override
  void dispose() {
    _chapterInput.dispose();
    super.dispose();
  }

  void _onJumpToChapter(String raw) {
    final query = raw.trim();
    if (query.isEmpty) return;

    final targetNum = double.tryParse(query);
    if (targetNum == null) {
      setState(() => _inputError = 'Invalid chapter number');
      return;
    }

    // Find which page contains this chapter number.
    // Chapters list is in ascending order (oldest to newest).
    int? matchedPage;
    for (var p = 1; p <= widget.totalPages; p++) {
      final slice = sliceChapterPage(
        chapters: widget.chapters,
        page: p,
        pageSize: widget.pageSize,
      );
      if (slice.isEmpty) continue;
      final newest = slice.first.number;
      final oldest = slice.last.number;

      if (slice.any((c) => c.number == targetNum)) {
        matchedPage = p;
        break;
      }

      // Check if target falls between oldest and newest numbers
      if (oldest > 0 && newest > 0) {
        final minNum = oldest < newest ? oldest : newest;
        final maxNum = oldest > newest ? oldest : newest;
        if (targetNum >= minNum && targetNum <= maxNum) {
          matchedPage = p;
          break;
        }
      }
    }

    // If still unmatched, find the closest chapter
    if (matchedPage == null && widget.chapters.isNotEmpty) {
      var minDiff = double.infinity;
      var bestIndex = 0;
      for (var i = 0; i < widget.chapters.length; i++) {
        final diff = (widget.chapters[i].number - targetNum).abs();
        if (diff < minDiff) {
          minDiff = diff;
          bestIndex = i;
        }
      }
      // Convert ascending index back to newest-first page
      final fromEnd = widget.chapters.length - 1 - bestIndex;
      matchedPage = (fromEnd ~/ widget.pageSize) + 1;
    }

    final target = (matchedPage ?? 1).clamp(1, widget.totalPages);
    HapticFeedback.selectionClick();
    widget.onPageSelected(target);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return KomaGlassSheet(
      title: 'Jump to Chapter / Page',
      avoidKeyboard: true,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _chapterInput,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    textInputAction: TextInputAction.done,
                    onSubmitted: _onJumpToChapter,
                    style: context.komaText.body,
                    decoration: InputDecoration(
                      hintText: 'Enter chapter # (e.g. 150)',
                      hintStyle: context.komaText.bodySmall,
                      errorText: _inputError,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      filled: true,
                      fillColor: colors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      prefixIcon: Icon(Icons.tag_rounded,
                          size: 18, color: colors.textMuted),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _onJumpToChapter(_chapterInput.text),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Go',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const rowExtent = 74.0;
                final cap = constraints.maxHeight.isFinite
                    ? math.min(constraints.maxHeight, 360.0)
                    : 360.0;
                final height =
                    math.min(widget.totalPages * rowExtent + 20.0, cap);
                return SizedBox(
                  height: height,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Page $page',
                                        style:
                                            context.komaText.bodyStrong.copyWith(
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
          ),
        ],
      ),
    );
  }
}
