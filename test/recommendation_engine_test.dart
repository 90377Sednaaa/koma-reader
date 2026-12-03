import 'package:flutter_test/flutter_test.dart';

import 'package:koma/services/recommendation_engine.dart';

void main() {
  test('orders seeds by frequency, most common first', () {
    expect(
      topGenres([
        ['Action', 'Drama', 'Comedy'],
        ['Action'],
      ]),
      ['Action', 'Comedy', 'Drama'],
    );
  });

  test('breaks count ties alphabetically', () {
    expect(
      topGenres([
        ['Romance'],
        ['Drama'],
        ['Action'],
      ]),
      ['Action', 'Drama', 'Romance'],
    );
  });

  test('caps the result at [count]', () {
    expect(
      topGenres([
        ['A', 'B', 'C', 'D'],
      ], count: 2),
      ['A', 'B'],
    );
  });

  test('defaults to three seeds', () {
    expect(
      topGenres([
        ['A', 'B', 'C', 'D'],
      ]),
      ['A', 'B', 'C'],
    );
  });

  test('empty input yields no seeds', () {
    expect(topGenres(const []), isEmpty);
    expect(topGenres([const []]), isEmpty);
  });

  test('ignores blank genre names', () {
    expect(
      topGenres([
        [' ', '', 'A'],
      ]),
      ['A'],
    );
  });
}
