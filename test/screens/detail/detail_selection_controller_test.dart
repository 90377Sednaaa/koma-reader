import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/screens/detail/detail_selection_controller.dart';

Chapter _ch(int n) => Chapter(id: 'c$n', number: n.toDouble(), title: 'Ch. $n');

void main() {
  test('toggle selects, deselects, and clears anchor when empty', () {
    final ctrl = DetailSelectionController();
    final c1 = _ch(1);
    final c2 = _ch(2);

    ctrl.toggle(c1);
    expect(ctrl.isSelecting, isTrue);
    expect(ctrl.selectedIds, {'c1'});
    expect(ctrl.lastSelected, c1);

    ctrl.toggle(c2);
    expect(ctrl.selectedIds, {'c1', 'c2'});
    expect(ctrl.lastSelected, c2);

    ctrl.toggle(c2);
    ctrl.toggle(c1);
    expect(ctrl.isSelecting, isFalse);
    expect(ctrl.lastSelected, isNull);
  });

  test('selectRange selects inclusively in both directions', () {
    final chapters = [for (var i = 1; i <= 6; i++) _ch(i)];
    final ctrl = DetailSelectionController();

    // Forward range 2..5
    ctrl.toggle(chapters[1]);
    expect(ctrl.selectRange(chapters[4], chapters), isTrue);
    expect(ctrl.selectedIds, {'c2', 'c3', 'c4', 'c5'});
    expect(ctrl.lastSelected, chapters[4]);

    // Backward range 5..1
    expect(ctrl.selectRange(chapters[0], chapters), isTrue);
    expect(ctrl.selectedIds, {'c1', 'c2', 'c3', 'c4', 'c5'});
  });

  test('selectRange falls back to toggle when anchor is missing', () {
    final chapters = [for (var i = 1; i <= 3; i++) _ch(i)];
    final ctrl = DetailSelectionController();

    expect(ctrl.selectRange(chapters[1], chapters), isFalse);
    expect(ctrl.selectedIds, {'c2'});
  });

  test('invert and toggleAll update selection cleanly', () {
    final chapters = [for (var i = 1; i <= 4; i++) _ch(i)];
    final ctrl = DetailSelectionController();

    ctrl.toggle(chapters[0]);
    ctrl.invert(chapters);
    expect(ctrl.selectedIds, {'c2', 'c3', 'c4'});

    ctrl.toggleAll(chapters);
    expect(ctrl.selectedIds, {'c1', 'c2', 'c3', 'c4'});

    ctrl.toggleAll(chapters);
    expect(ctrl.isSelecting, isFalse);
    expect(ctrl.lastSelected, isNull);
  });
}
