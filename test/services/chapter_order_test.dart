import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/chapter_order.dart';

class _Row {
  _Row(this.label, {this.number = 0, this.date});
  final String label;
  final double number;
  final DateTime? date;
}

List<String> _order(List<_Row> rows, {bool domNewestFirst = true}) =>
    oldestFirst(
      rows,
      domIsNewestFirst: domNewestFirst,
      numberOf: (row) => row.number,
      dateOf: (row) => row.date,
    ).map((row) => row.label).toList();

DateTime _d(int day) => DateTime.utc(2024, 1, day);

void main() {
  test('numbers win over the declared DOM direction', () {
    // The list already arrives ascending. Blindly reversing it (the old
    // behaviour) would invert the whole series.
    final rows = [
      _Row('c1', number: 1),
      _Row('c2', number: 2),
      _Row('c3', number: 3),
    ];
    expect(_order(rows), ['c1', 'c2', 'c3']);
  });

  test('sorts a newest-first list ascending', () {
    final rows = [
      _Row('c3', number: 3),
      _Row('c2', number: 2),
      _Row('c1', number: 1),
    ];
    expect(_order(rows), ['c1', 'c2', 'c3']);
  });

  test('breaks number ties by upload date', () {
    final rows = [
      _Row('b', number: 1, date: _d(2)),
      _Row('a', number: 1, date: _d(1)),
    ];
    expect(_order(rows), ['a', 'b']);
  });

  test('falls back to dates when the labels carry no numbers', () {
    final rows = [
      _Row('late', date: _d(3)),
      _Row('early', date: _d(1)),
      _Row('middle', date: _d(2)),
    ];
    expect(_order(rows), ['early', 'middle', 'late']);
  });

  test('parks unnumbered rows after the numbered run', () {
    final rows = [
      _Row('extra', date: _d(9)),
      _Row('c2', number: 2, date: _d(2)),
      _Row('c1', number: 1, date: _d(1)),
    ];
    expect(_order(rows), ['c1', 'c2', 'extra']);
  });

  test('trusts the declared direction only when there is no signal', () {
    final rows = [_Row('a'), _Row('b'), _Row('c')];
    expect(_order(rows, domNewestFirst: true), ['c', 'b', 'a']);
    expect(_order(rows, domNewestFirst: false), ['a', 'b', 'c']);
  });

  test('leaves a single row and an empty list untouched', () {
    expect(_order(const []), isEmpty);
    expect(_order([_Row('only')]), ['only']);
  });
}
