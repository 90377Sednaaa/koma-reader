import 'package:koma/screens/reader/edge_slots.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ChapterChainLayout', () {
    test('1 chapter layout item counts and resolution', () {
      const layout = ChapterChainLayout(
        chapters: [ChainChapter(chapterIndex: 0, pageCount: 5)],
        hasPrev: true,
        prevLabel: 'Ch. 0',
        hasNext: true,
        nextLabel: 'Ch. 2',
      );

      expect(layout.itemCount, 7); // 1 backward + 5 pages + 1 forward
      expect(layout.startRawIndexFor(0), 1);
      expect(layout.startRawIndexForChapter(0), 1);

      // Raw 0: prevInfo
      final r0 = layout.resolve(0);
      expect(r0.isPrevInfo, isTrue);
      expect(r0.neighborLabel, 'Ch. 0');

      // Raw 1..5: Ch 0 pages 0..4
      for (var raw = 1; raw <= 5; raw++) {
        final item = layout.resolve(raw);
        expect(item.isPage, isTrue);
        expect(item.chapterIndex, 0);
        expect(item.pageIndex, raw - 1);
      }

      // Raw 6: finishedInfo
      final r6 = layout.resolve(6);
      expect(r6.isFinishedInfo, isTrue);
      expect(r6.chapterIndex, 0);
      expect(r6.neighborLabel, 'Ch. 2');
    });

    test('multi-chapter layout item counts and contiguous resolution', () {
      const layout = ChapterChainLayout(
        chapters: [
          ChainChapter(chapterIndex: 0, pageCount: 5),
          ChainChapter(chapterIndex: 1, pageCount: 3),
        ],
        hasPrev: false,
        prevLabel: null,
        hasNext: true,
        nextLabel: 'Ch. 3',
      );

      // Total items: 1 (backward) + (5 + 1) + (3 + 1) = 11 items.
      expect(layout.itemCount, 11);
      expect(layout.startRawIndexFor(0), 1);
      expect(layout.startRawIndexFor(1), 7);
      expect(layout.startRawIndexForChapter(0), 1);
      expect(layout.startRawIndexForChapter(1), 7);

      // Raw 0: deadEnd (no prev)
      final r0 = layout.resolve(0);
      expect(r0.isDeadEnd, isTrue);

      // Raw 1..5: Chapter 0 pages 0..4
      for (var raw = 1; raw <= 5; raw++) {
        final item = layout.resolve(raw);
        expect(item.isPage, isTrue);
        expect(item.chapterIndex, 0);
        expect(item.pageIndex, raw - 1);
      }

      // Raw 6: Chapter 0 finishedInfo
      final r6 = layout.resolve(6);
      expect(r6.isFinishedInfo, isTrue);
      expect(r6.chapterIndex, 0);

      // Raw 7..9: Chapter 1 pages 0..2 (CONTINUOUS SWIPE INTO NEXT CHAPTER)
      for (var raw = 7; raw <= 9; raw++) {
        final item = layout.resolve(raw);
        expect(item.isPage, isTrue);
        expect(item.chapterIndex, 1);
        expect(item.pageIndex, raw - 7);
      }

      // Raw 10: Chapter 1 finishedInfo
      final r10 = layout.resolve(10);
      expect(r10.isFinishedInfo, isTrue);
      expect(r10.chapterIndex, 1);
      expect(r10.neighborLabel, 'Ch. 3');
    });

    test('multi-chapter layout end of series lands on deadEnd', () {
      const layout = ChapterChainLayout(
        chapters: [
          ChainChapter(chapterIndex: 0, pageCount: 3),
          ChainChapter(chapterIndex: 1, pageCount: 2),
        ],
        hasPrev: true,
        prevLabel: 'Ch. 0',
        hasNext: false,
        nextLabel: null,
      );

      // Raw 7 is transition after chapter 1 (last chapter in series)
      final r7 = layout.resolve(7);
      expect(r7.isDeadEnd, isTrue);
      expect(r7.chapterIndex, 1);
    });
  });

  group('forwardSlots', () {
    test('has next: finishedInfo slot', () {
      final slots = forwardSlots(hasNext: true, nextLabel: 'Ch. 68');
      expect(slots, hasLength(1));
      expect(slots[0].kind, EdgeSlotKind.finishedInfo);
      expect(slots[0].neighborLabel, 'Ch. 68');
    });

    test('no next: single deadEnd', () {
      final slots = forwardSlots(hasNext: false, nextLabel: null);
      expect(slots, hasLength(1));
      expect(slots.single.kind, EdgeSlotKind.deadEnd);
    });
  });

  group('backwardSlots', () {
    test('has prev: prevInfo slot', () {
      final slots = backwardSlots(hasPrev: true, prevLabel: 'Ch. 48');
      expect(slots, hasLength(1));
      expect(slots[0].kind, EdgeSlotKind.prevInfo);
      expect(slots[0].neighborLabel, 'Ch. 48');
    });

    test('no prev: single deadEnd', () {
      final slots = backwardSlots(hasPrev: false, prevLabel: null);
      expect(slots.single.kind, EdgeSlotKind.deadEnd);
    });
  });

  test('display-index mapping helper', () {
    // pages = 5, prevSlots = 1, forward slots = 1.
    // displayIndex -1 -> prevInfo.
    // displayIndex 5 -> finishedInfo.
    expect(
        slotKindAt(
            displayIndex: -1,
            pageCount: 5,
            backward: backwardSlots(hasPrev: true, prevLabel: 'P'),
            forward: forwardSlots(hasNext: true, nextLabel: 'N')),
        EdgeSlotKind.prevInfo);
    expect(
        slotKindAt(
            displayIndex: 5,
            pageCount: 5,
            backward: backwardSlots(hasPrev: true, prevLabel: 'P'),
            forward: forwardSlots(hasNext: true, nextLabel: 'N')),
        EdgeSlotKind.finishedInfo);
    expect(
        slotKindAt(
            displayIndex: 2,
            pageCount: 5,
            backward: backwardSlots(hasPrev: true, prevLabel: 'P'),
            forward: forwardSlots(hasNext: true, nextLabel: 'N')),
        EdgeSlotKind.page);
  });

  test('raw gallery index translation (integration shape)', () {
    const n = 5;
    EdgeSlotKind kindFor(int rawIndex, bool hasPrev, bool hasNext,
        {required int backward}) {
      return slotKindAt(
        displayIndex: rawToShifted(rawIndex, backward),
        pageCount: n,
        backward: backwardSlots(hasPrev: hasPrev, prevLabel: 'P'),
        forward: forwardSlots(hasNext: hasNext, nextLabel: 'N'),
      );
    }

    // (hasPrev, hasNext): b=1, f=1, itemCount=7.
    expect(kindFor(0, true, true, backward: 1), EdgeSlotKind.prevInfo);
    for (var raw = 1; raw <= 5; raw++) {
      expect(kindFor(raw, true, true, backward: 1), EdgeSlotKind.page,
          reason: 'raw $raw must be a real page');
    }
    expect(kindFor(6, true, true, backward: 1), EdgeSlotKind.finishedInfo);

    // (false, true): b=1, f=1, itemCount=7.
    expect(kindFor(0, false, true, backward: 1), EdgeSlotKind.deadEnd);
    for (var raw = 1; raw <= 5; raw++) {
      expect(kindFor(raw, false, true, backward: 1), EdgeSlotKind.page,
          reason: 'raw $raw must be a real page');
    }
    expect(kindFor(6, false, true, backward: 1), EdgeSlotKind.finishedInfo);

    // (true, false): b=1, f=1, itemCount=7.
    expect(kindFor(0, true, false, backward: 1), EdgeSlotKind.prevInfo);
    for (var raw = 1; raw <= 5; raw++) {
      expect(kindFor(raw, true, false, backward: 1), EdgeSlotKind.page,
          reason: 'raw $raw must be a real page');
    }
    expect(kindFor(6, true, false, backward: 1), EdgeSlotKind.deadEnd);

    // (false, false): b=1, f=1, itemCount=7.
    expect(kindFor(0, false, false, backward: 1), EdgeSlotKind.deadEnd);
    for (var raw = 1; raw <= 5; raw++) {
      expect(kindFor(raw, false, false, backward: 1), EdgeSlotKind.page,
          reason: 'raw $raw must be a real page');
    }
    expect(kindFor(6, false, false, backward: 1), EdgeSlotKind.deadEnd);
  });

  group('VerticalListLayout', () {
    const layout = VerticalListLayout(
      backwardSlots: 1,
      pageCount: 3,
      forwardSlots: 1,
      pageExtent: 100,
      slotExtent: 50,
    );

    test('itemCount mirrors the paged formula', () {
      expect(layout.itemCount, 5); // 1 + 3 + 1
    });

    test('itemTop walks slots -> pages -> forward slots', () {
      expect(layout.itemTop(0), 0);
      expect(layout.itemTop(1), 50); // first page starts below backward slot
      expect(layout.itemTop(2), 150);
      expect(layout.itemTop(3), 250);
      expect(layout.itemTop(4), 350); // forward slot
      expect(layout.itemTop(5), 400); // end of list
    });

    test('tileExtent distinguishes page tiles from slot tiles', () {
      expect(layout.tileExtent(0), 50);
      expect(layout.tileExtent(1), 100);
      expect(layout.tileExtent(2), 100);
      expect(layout.tileExtent(3), 100);
      expect(layout.tileExtent(4), 50);
    });

    test('itemAt maps anchors onto the containing tile', () {
      expect(layout.itemAt(0), 0);
      expect(layout.itemAt(49), 0);
      expect(layout.itemAt(50), 1);
      expect(layout.itemAt(149), 1);
      expect(layout.itemAt(150), 2);
      expect(layout.itemAt(249), 2);
      expect(layout.itemAt(250), 3);
      expect(layout.itemAt(349), 3);
      expect(layout.itemAt(350), 4);
      expect(layout.itemAt(399), 4);
    });

    test('round trip: anchor stays inside its own tile band', () {
      for (var raw = 0; raw < layout.itemCount; raw++) {
        final top = layout.itemTop(raw);
        final height = layout.tileExtent(raw);
        final mid = top + height / 2;
        expect(layout.itemAt(mid), raw,
            reason: 'midpoint of tile $raw must map back to $raw');
      }
    });

    test('cold-start anchor rests on page 0, never inside band 0', () {
      final startPageTop = layout.itemTop(layout.backwardSlots);
      expect(startPageTop, 50);
      const viewport = 50.0;
      final raw = layout.itemAt(startPageTop + viewport / 2);
      expect(
        slotKindAt(
          displayIndex: rawToShifted(raw, layout.backwardSlots),
          pageCount: layout.pageCount,
          backward: backwardSlots(hasPrev: true, prevLabel: 'P'),
          forward: forwardSlots(hasNext: true, nextLabel: 'N'),
        ),
        EdgeSlotKind.page,
      );
    });

    group('measured page extents', () {
      const measured = VerticalListLayout(
        backwardSlots: 1,
        pageCount: 3,
        forwardSlots: 1,
        pageExtent: 100,
        slotExtent: 50,
        pageExtents: [300, 300, 300],
      );

      test('itemTop follows the measured heights', () {
        expect(measured.itemTop(0), 0);
        expect(measured.itemTop(1), 50); // first page
        expect(measured.itemTop(2), 350); // 50 + 300
        expect(measured.itemTop(3), 650);
        expect(measured.itemTop(4), 950); // finishedInfo
        expect(measured.itemTop(5), 1000); // end of list
      });

      test('itemAt follows the measured heights', () {
        expect(measured.itemAt(50), 1);
        expect(measured.itemAt(349), 1);
        expect(measured.itemAt(350), 2);
        expect(measured.itemAt(650), 3);
        expect(measured.itemAt(949), 3);
        expect(measured.itemAt(950), 4);
      });

      test('the end of the strip lands on finishedInfo', () {
        const viewport = 50.0;
        final totalHeight = measured.itemTop(measured.itemCount);
        final raw = measured.itemAt(totalHeight - viewport + viewport / 2);
        expect(
          slotKindAt(
            displayIndex: rawToShifted(raw, measured.backwardSlots),
            pageCount: measured.pageCount,
            backward: backwardSlots(hasPrev: false, prevLabel: null),
            forward: forwardSlots(hasNext: true, nextLabel: 'N'),
          ),
          EdgeSlotKind.finishedInfo,
        );
      });

      test('an unmeasured page falls back to the assumed height', () {
        const partial = VerticalListLayout(
          backwardSlots: 1,
          pageCount: 3,
          forwardSlots: 1,
          pageExtent: 100,
          slotExtent: 50,
          pageExtents: [300, 0, 0],
        );
        expect(partial.extentOfPage(0), 300);
        expect(partial.extentOfPage(1), 100);
        expect(partial.extentOfPage(2), 100);
        expect(partial.itemTop(3), 450);
      });
    });

    group('chained chapters', () {
      const chain = ChapterChainLayout(
        chapters: [
          ChainChapter(chapterIndex: 0, pageCount: 2),
          ChainChapter(chapterIndex: 1, pageCount: 3),
        ],
        hasPrev: false,
        prevLabel: null,
        hasNext: true,
        nextLabel: 'Ch. 3',
      );
      final heights = <(int, int), double>{
        (0, 0): 200,
        (0, 1): 250,
        (1, 0): 300,
        (1, 1): 300,
        (1, 2): 300,
      };
      final chained = VerticalListLayout(
        chainLayout: chain,
        pageExtent: 100,
        slotExtent: 50,
        chainPageExtent: (ch, p) => heights[(ch, p)] ?? 100,
      );

      test('itemTop walks across chained chapters and transition slots', () {
        expect(chained.itemTop(0), 0); // deadEnd / prev
        expect(chained.itemTop(1), 50); // Ch 0 p0
        expect(chained.itemTop(2), 250); // Ch 0 p1
        expect(chained.itemTop(3), 500); // Finished Ch 0
        expect(chained.itemTop(4), 550); // Ch 1 p0
        expect(chained.itemTop(5), 850); // Ch 1 p1
        expect(chained.itemTop(6), 1150); // Ch 1 p2
        expect(chained.itemTop(7), 1450); // Finished Ch 1
        expect(chained.itemTop(8), 1500); // end of chain
      });

      test('itemAt resolves every chained page and transition slot', () {
        expect(chained.itemAt(0), 0);
        expect(chained.itemAt(50), 1);
        expect(chained.itemAt(250), 2);
        expect(chained.itemAt(500), 3);
        expect(chained.itemAt(549), 3);
        expect(chained.itemAt(550), 4);
        expect(chained.itemAt(850), 5);
        expect(chained.itemAt(1150), 6);
        expect(chained.itemAt(1450), 7);
        expect(chained.itemAt(2000), 7);
      });
    });
  });
}
