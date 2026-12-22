/// Pure slot math for reader chapter transitions (Mihon-style).
///
/// Each edge gets ONE transition slot when a neighbor chapter exists
/// (info "Finished Ch. N / Next: Ch. M" with next-chapter action)
/// and ONE dead-end slot when it does not (with Back-to-Details action).
library;

enum EdgeSlotKind {
  prevChapterPreview,
  prevInfo,
  page,
  finishedInfo,
  nextChapterPreview,
  deadEnd,
}

class EdgeSlot {
  const EdgeSlot(this.kind, this.neighborLabel);

  final EdgeSlotKind kind;

  /// Neighbor chapter label when kind is info; null otherwise.
  final String? neighborLabel;
}

/// Info and preview slots carry [nextLabel]/[prevLabel] so widget rendering never re-derives them.
List<EdgeSlot> forwardSlots(
        {required bool hasNext, required String? nextLabel}) =>
    hasNext
        ? [EdgeSlot(EdgeSlotKind.finishedInfo, nextLabel)]
        : const [EdgeSlot(EdgeSlotKind.deadEnd, null)];

List<EdgeSlot> backwardSlots(
        {required bool hasPrev, required String? prevLabel}) =>
    hasPrev
        ? [EdgeSlot(EdgeSlotKind.prevInfo, prevLabel)]
        : const [EdgeSlot(EdgeSlotKind.deadEnd, null)];

/// A chapter entry in the continuous multi-chapter reader chain.
class ChainChapter {
  const ChainChapter({
    required this.chapterIndex,
    required this.pageCount,
    this.splitPages = const <int>{},
  });

  final int chapterIndex;
  final int pageCount;

  /// Logical page indices within this chapter that are split into two
  /// consecutive half-page slots (`spreadHalf: 0` then `spreadHalf: 1`).
  final Set<int> splitPages;

  /// Number of pager slots occupied by pages in this chapter (excluding its
  /// trailing transition slot).
  int get slotCount {
    if (splitPages.isEmpty) return pageCount;
    var extra = 0;
    for (final page in splitPages) {
      if (page >= 0 && page < pageCount) extra++;
    }
    return pageCount + extra;
  }
}

/// Resolved item from a contiguous multi-chapter reader chain.
class ChainItem {
  const ChainItem.page({
    required this.chapterIndex,
    required this.pageIndex,
    this.spreadHalf,
  })  : slotKind = EdgeSlotKind.page,
        neighborLabel = null;

  const ChainItem.slot({
    required this.slotKind,
    this.neighborLabel,
    this.chapterIndex = -1,
  })  : pageIndex = -1,
        spreadHalf = null;

  final EdgeSlotKind slotKind;
  final int chapterIndex;
  final int pageIndex;

  /// `0` = first reading half, `1` = second reading half when a double-page
  /// spread is split into two adjacent pager slots; `null` for unsplit pages.
  final int? spreadHalf;
  final String? neighborLabel;

  bool get isPage => slotKind == EdgeSlotKind.page;
  bool get isFinishedInfo => slotKind == EdgeSlotKind.finishedInfo;
  bool get isPrevInfo => slotKind == EdgeSlotKind.prevInfo;
  bool get isDeadEnd => slotKind == EdgeSlotKind.deadEnd;
}

/// Continuous multi-chapter layout engine.
///
/// Buffers the current chapter and upcoming preloaded chapters in a single
/// continuous sequence:
/// [backwardSlot] -> [Ch 1 Pages] -> [Finished Ch 1] -> [Ch 2 Pages] -> [Finished Ch 2]
///
/// This eliminates gesture clamping and out-of-bounds controller jumps, allowing
/// immediate swiping to next panels with 0ms delay and zero blackscreen blink.
class ChapterChainLayout {
  const ChapterChainLayout({
    required this.chapters,
    required this.hasPrev,
    required this.prevLabel,
    required this.hasNext,
    required this.nextLabel,
    this.alwaysShowChapterTransition = true,
    this.chapterGapAfterIndices = const <int>{},
  });

  final List<ChainChapter> chapters;
  final bool hasPrev;
  final String? prevLabel;
  final bool hasNext;
  final String? nextLabel;

  /// Mirrors Mihon's `ReaderPreferences.alwaysShowChapterTransition` (default
  /// `true`). When `false`, the interstitial transition page between two
  /// loaded consecutive chapters is omitted unless there is a chapter gap.
  final bool alwaysShowChapterTransition;

  /// Chapter indices after which a missing-chapter gap exists; transition
  /// pages are preserved at gaps even when [alwaysShowChapterTransition] is
  /// `false`.
  final Set<int> chapterGapAfterIndices;

  int get backwardSlotCount => 1;

  /// Whether chapter at position [chapterChainIndex] in [chapters] is followed
  /// by a trailing transition/dead-end slot.
  bool hasTrailingTransition(int chapterChainIndex) {
    if (chapterChainIndex < 0 || chapterChainIndex >= chapters.length) {
      return false;
    }
    if (chapterChainIndex == chapters.length - 1) return true;
    if (alwaysShowChapterTransition) return true;
    return chapterGapAfterIndices.contains(
      chapters[chapterChainIndex].chapterIndex,
    );
  }

  /// Total count of items in the chain:
  /// 1 backward slot + each chapter's page slots (+1 transition slot when shown).
  int get itemCount {
    if (chapters.isEmpty) return 1;
    var count = 1;
    for (var i = 0; i < chapters.length; i++) {
      count += chapters[i].slotCount + (hasTrailingTransition(i) ? 1 : 0);
    }
    return count;
  }

  /// Start raw index for chapter at [chapterChainIndex] in [chapters].
  int startRawIndexFor(int chapterChainIndex) {
    var index = 1;
    for (var i = 0; i < chapterChainIndex && i < chapters.length; i++) {
      index += chapters[i].slotCount + (hasTrailingTransition(i) ? 1 : 0);
    }
    return index;
  }

  /// Start raw index for a chapter by its [chapterIndex].
  int? startRawIndexForChapter(int chapterIndex) {
    var index = 1;
    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      if (ch.chapterIndex == chapterIndex) return index;
      index += ch.slotCount + (hasTrailingTransition(i) ? 1 : 0);
    }
    return null;
  }

  /// Raw slot index for ([chapterIndex], [pageIndex]), accounting for any
  /// earlier split double-page spreads in the chapter.
  int? rawIndexForPage(
    int chapterIndex,
    int pageIndex, {
    int spreadHalf = 0,
  }) {
    var cursor = 1;
    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      if (ch.chapterIndex == chapterIndex) {
        if (ch.pageCount <= 0) return cursor;
        final target = pageIndex.clamp(0, ch.pageCount - 1);
        if (ch.splitPages.isEmpty) return cursor + target;
        var offset = 0;
        for (var p = 0; p < target; p++) {
          offset += ch.splitPages.contains(p) ? 2 : 1;
        }
        if (spreadHalf == 1 && ch.splitPages.contains(target)) {
          offset += 1;
        }
        return cursor + offset;
      }
      cursor += ch.slotCount + (hasTrailingTransition(i) ? 1 : 0);
    }
    return null;
  }

  /// Raw index of the transition/dead-end slot identified by ([kind],
  /// [chapterIndex]) -- the slot half of "stay on the same item" remapping
  /// when the chain grows in front of the reader (see
  /// `rawIndexForPage` for pages). Null when no such slot exists.
  int? rawIndexForSlotKind(EdgeSlotKind kind, int chapterIndex) {
    for (var raw = 0; raw < itemCount; raw++) {
      final item = resolve(raw);
      if (!item.isPage &&
          item.slotKind == kind &&
          item.chapterIndex == chapterIndex) {
        return raw;
      }
    }
    return null;
  }

  /// Resolves any [rawIndex] to its [ChainItem].
  ChainItem resolve(int rawIndex) {
    if (rawIndex <= 0) {
      return hasPrev
          ? ChainItem.slot(slotKind: EdgeSlotKind.prevInfo, neighborLabel: prevLabel)
          : const ChainItem.slot(slotKind: EdgeSlotKind.deadEnd);
    }
    var cursor = 1;
    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final slots = ch.slotCount;
      if (rawIndex < cursor + slots) {
        final localSlot = rawIndex - cursor;
        if (ch.splitPages.isEmpty) {
          return ChainItem.page(
            chapterIndex: ch.chapterIndex,
            pageIndex: localSlot,
          );
        }
        var s = 0;
        for (var p = 0; p < ch.pageCount; p++) {
          if (ch.splitPages.contains(p)) {
            if (localSlot == s) {
              return ChainItem.page(
                chapterIndex: ch.chapterIndex,
                pageIndex: p,
                spreadHalf: 0,
              );
            }
            if (localSlot == s + 1) {
              return ChainItem.page(
                chapterIndex: ch.chapterIndex,
                pageIndex: p,
                spreadHalf: 1,
              );
            }
            s += 2;
          } else {
            if (localSlot == s) {
              return ChainItem.page(
                chapterIndex: ch.chapterIndex,
                pageIndex: p,
              );
            }
            s += 1;
          }
        }
      }
      cursor += slots;
      if (hasTrailingTransition(i)) {
        if (rawIndex == cursor) {
          final isLastInChain = i == chapters.length - 1;
          final isLastInSeries = isLastInChain && !hasNext;
          if (isLastInSeries) {
            return ChainItem.slot(
              slotKind: EdgeSlotKind.deadEnd,
              chapterIndex: ch.chapterIndex,
            );
          }
          return ChainItem.slot(
            slotKind: EdgeSlotKind.finishedInfo,
            neighborLabel: isLastInChain ? nextLabel : null,
            chapterIndex: ch.chapterIndex,
          );
        }
        cursor += 1;
      }
    }
    return const ChainItem.slot(slotKind: EdgeSlotKind.deadEnd);
  }
}

/// PhotoViewGallery / ListView hand out RAW item indexes in
/// [0, itemCount) where real pages live at
/// [backwardCount, backwardCount + pageCount). Shift a raw index into
/// slot coordinates - pages at [0, pageCount), backward slots negative -
/// which is the coordinate system [slotAt]/[slotKindAt] speak.
int rawToShifted(int rawIndex, int backwardCount) =>
    rawIndex - backwardCount;

/// Resolved slot for a PhotoViewGallery/ListView display index. Display
/// indexes below 0 walk [backward] from nearest (-1) outward, indexes >=
/// [pageCount] walk [forward] from nearest upward; anything out of range
/// clamps to that side's outermost slot.
EdgeSlot slotAt({
  required int displayIndex,
  required int pageCount,
  required List<EdgeSlot> backward,
  required List<EdgeSlot> forward,
}) {
  if (displayIndex >= 0 && displayIndex < pageCount) {
    return const EdgeSlot(EdgeSlotKind.page, null);
  }
  if (displayIndex < 0) {
    final i = -1 - displayIndex;
    return i < backward.length ? backward[i] : backward.last;
  }
  final i = displayIndex - pageCount;
  return i < forward.length ? forward[i] : forward.last;
}

/// Kind-only view of [slotAt].
EdgeSlotKind slotKindAt({
  required int displayIndex,
  required int pageCount,
  required List<EdgeSlot> backward,
  required List<EdgeSlot> forward,
}) =>
    slotAt(
      displayIndex: displayIndex,
      pageCount: pageCount,
      backward: backward,
      forward: forward,
    ).kind;

/// Scroll geometry of the VERTICAL reader list.
///
/// The list is not uniform: real pages are as tall as their image while
/// edge slots fill the viewport ([slotExtent] tall). Backward slots stack
/// above the pages, forward slots below - exactly the order
/// ListView.builder hands out - so raw indexes here feed straight into
/// [rawToShifted]/[slotKindAt].
///
/// A page tile's height is only known once the tile is laid out, so
/// [pageExtents] carries the MEASURED heights (a zero entry means "not
/// measured yet" and falls back to [pageExtent], the chapter's typical
/// page height). Without the real heights the scroll-to-index mapping
/// drifts away from the truth, and the end-of-strip trigger ends up out of
/// reach - the reader would scroll past the last page and never reach the
/// next-chapter tile.
class VerticalListLayout {
  const VerticalListLayout({
    this.chainLayout,
    this.backwardSlots = 1,
    this.pageCount = 0,
    this.forwardSlots = 1,
    required this.pageExtent,
    required this.slotExtent,
    this.pageExtents,
    this.chainPageExtent,
  });

  final ChapterChainLayout? chainLayout;
  final int backwardSlots;
  final int pageCount;
  final int forwardSlots;

  /// Height assumed for a page whose real height is not known yet.
  final double pageExtent;
  final double slotExtent;

  /// Measured height of every page tile, indexed by page. A zero (or
  /// missing) entry falls back to [pageExtent].
  final List<double>? pageExtents;

  /// Optional per-chapter measured height lookup for multi-chapter chains.
  final double Function(int chapterIndex, int pageIndex)? chainPageExtent;

  int get itemCount => chainLayout != null
      ? chainLayout!.itemCount
      : backwardSlots + pageCount + forwardSlots;

  /// Height of page [page]: the measured one when known.
  double extentOfPage(int page) {
    final extents = pageExtents;
    if (extents != null && page >= 0 && page < extents.length) {
      final extent = extents[page];
      if (extent > 0) return extent;
    }
    return pageExtent;
  }

  double _extentOfChainPage(int chapterIndex, int pageIndex) {
    final lookup = chainPageExtent;
    if (lookup != null) {
      final measured = lookup(chapterIndex, pageIndex);
      if (measured > 0) return measured;
    }
    if (chainLayout != null && chainLayout!.chapters.length == 1) {
      return extentOfPage(pageIndex);
    }
    return pageExtent;
  }

  double get _pagesTop => backwardSlots * slotExtent;

  /// Total height of the page band.
  double get _pagesHeight {
    var sum = 0.0;
    for (var page = 0; page < pageCount; page++) {
      sum += extentOfPage(page);
    }
    return sum;
  }

  double get _forwardTop => _pagesTop + _pagesHeight;

  bool _isPage(int raw) => chainLayout != null
      ? chainLayout!.resolve(raw).isPage
      : raw >= backwardSlots && raw < backwardSlots + pageCount;

  /// Tile height for a raw list index.
  double tileExtent(int raw) => _isPage(raw) ? pageExtent : slotExtent;

  /// Height of one chapter's whole page band (every page slot stacked).
  ///
  /// A page split into two reading halves occupies two slots, exactly like
  /// [ChainChapter.slotCount] and [ChapterChainLayout.resolve] say, so this
  /// band is measured in SLOT space - the same space raw indexes live in.
  double _pageBandHeight(ChainChapter ch) {
    var height = 0.0;
    for (var p = 0; p < ch.pageCount; p++) {
      height +=
          _extentOfChainPage(ch.chapterIndex, p) * (ch.splitPages.contains(p) ? 2 : 1);
    }
    return height;
  }

  /// Offset of local page slot [localSlot] from the top of its page band.
  double _pageBandOffset(ChainChapter ch, int localSlot) {
    var offset = 0.0;
    var slot = 0;
    for (var p = 0; p < ch.pageCount; p++) {
      final extent = _extentOfChainPage(ch.chapterIndex, p);
      final width = ch.splitPages.contains(p) ? 2 : 1;
      if (localSlot < slot + width) {
        return offset + (localSlot - slot) * extent;
      }
      slot += width;
      offset += extent * width;
    }
    return offset;
  }

  /// Scroll offset of raw item [raw]'s top edge. Accepts `itemCount` (the
  /// very end of the list); anything else clamps into `[0, itemCount]`.
  ///
  /// Raw indexes are SLOT coordinates, so the walk below advances by
  /// [ChainChapter.slotCount] and never by `pageCount`: with a split page in
  /// the chapter the two disagree, and a raw that names page N would be
  /// resolved onto page N-1. The walk also stops inside the page band and
  /// returns that band's own offset instead of falling through to the total
  /// content height - falling through meant "scroll to the very bottom",
  /// i.e. onto the trailing FINISHED tile, for any raw past the last page.
  double itemTop(int raw) {
    final clamped = raw.clamp(0, itemCount);
    final chain = chainLayout;
    if (chain != null) {
      if (clamped <= 0) return 0.0;
      var y = slotExtent;
      var cursor = 1;
      for (var i = 0; i < chain.chapters.length; i++) {
        final ch = chain.chapters[i];
        if (clamped < cursor + ch.slotCount) {
          return y + _pageBandOffset(ch, clamped - cursor);
        }
        y += _pageBandHeight(ch);
        cursor += ch.slotCount;
        if (chain.hasTrailingTransition(i)) {
          if (clamped == cursor) return y;
          y += slotExtent;
          cursor += 1;
        }
      }
      return y;
    }
    if (clamped <= backwardSlots) return clamped * slotExtent;
    if (clamped <= backwardSlots + pageCount) {
      var y = _pagesTop;
      for (var page = 0; page < clamped - backwardSlots; page++) {
        y += extentOfPage(page);
      }
      return y;
    }
    return _forwardTop + (clamped - backwardSlots - pageCount) * slotExtent;
  }

  /// Raw item whose tile contains scroll anchor [y] - caller adds the
  /// viewport fraction it cares about (e.g. offset + height / 2 for the
  /// centre). Out-of-range anchors clamp to the outermost item, so
  /// rubber-band overscroll rests on the nearest edge slot.
  int itemAt(double y) {
    final chain = chainLayout;
    if (chain != null) {
      if (y < slotExtent) return 0;
      var offset = slotExtent;
      var cursor = 1;
      for (var i = 0; i < chain.chapters.length; i++) {
        final ch = chain.chapters[i];
        for (var p = 0; p < ch.pageCount; p++) {
          final extent = _extentOfChainPage(ch.chapterIndex, p);
          final width = ch.splitPages.contains(p) ? 2 : 1;
          for (var half = 0; half < width; half++) {
            if (y < offset + extent) return cursor;
            offset += extent;
            cursor += 1;
          }
        }
        if (chain.hasTrailingTransition(i)) {
          if (y < offset + slotExtent) return cursor;
          offset += slotExtent;
          cursor += 1;
        }
      }
      return (itemCount - 1).clamp(0, itemCount);
    }
    if (y < _pagesTop) {
      return (y / slotExtent).floor().clamp(0, backwardSlots - 1);
    }
    if (y < _forwardTop) {
      var offset = _pagesTop;
      for (var page = 0; page < pageCount; page++) {
        final extent = extentOfPage(page);
        if (y < offset + extent) return backwardSlots + page;
        offset += extent;
      }
      return backwardSlots + pageCount - 1;
    }
    final raw =
        backwardSlots + pageCount + ((y - _forwardTop) / slotExtent).floor();
    return raw.clamp(0, itemCount - 1);
  }
}
