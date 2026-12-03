import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';

/// The serialized shape the native host actually returns for MangaFire.
List<Map<String, dynamic>> _mangaFireDefaults() => [
      {'type': 'header', 'name': 'Content Rating'},
      {
        'type': 'group',
        'name': 'Content Rating',
        'items': [
          {'type': 'checkbox', 'name': 'Safe', 'state': false},
          {'type': 'checkbox', 'name': 'Suggestive', 'state': false},
        ],
      },
      {
        'type': 'select',
        'name': 'Genre and theme match mode',
        'values': ['AND', 'OR'],
        'state': 0,
      },
      {
        'type': 'sort',
        'name': 'Sort by',
        'values': ['Best match', 'Newest'],
        'state': {'index': 0, 'ascending': false},
      },
      {'type': 'text', 'name': 'Year', 'state': ''},
    ];

void main() {
  group('mihonFilterListIsActive', () {
    test('a freshly fetched native list is NOT active', () {
      final defaults = _mangaFireDefaults();

      expect(mihonFilterListIsActive(defaults), isFalse);
      expect(mihonFilterListIsActive(defaults, defaults: defaults), isFalse);
      expect(mihonActiveFilterCount(defaults, defaults: defaults), 0);
    });

    test('a source that defaults to descending sort is still not active', () {
      // The reported bug: "Sort by" defaults to index 0 / ascending=false for
      // MangaFire, so a canonical-state comparison called it active and the
      // screen flipped into search mode with no query.
      final defaults = _mangaFireDefaults();

      expect(mihonFilterListIsActive(defaults, defaults: defaults), isFalse);
      // With no pristine defaults the direction is unknowable, so the
      // fallback compares the index only - never a false positive.
      expect(mihonFilterListIsActive(defaults), isFalse);
    });

    test('changing a select index makes the list active', () {
      final defaults = _mangaFireDefaults();
      final applied = [
        for (final f in defaults) Map<String, dynamic>.from(f),
      ];
      applied[2] = {...applied[2], 'state': 1};

      expect(mihonFilterListIsActive(applied, defaults: defaults), isTrue);
      expect(mihonActiveFilterCount(applied, defaults: defaults), 1);
    });

    test('toggling a nested checkbox in a group counts once', () {
      final defaults = _mangaFireDefaults();
      final applied = [
        for (final f in defaults)
          f['type'] == 'group'
              ? {
                  ...f,
                  'items': [
                    for (final item in (f['items'] as List))
                      {...item as Map<String, dynamic>},
                  ],
                }
              : Map<String, dynamic>.from(f),
      ];
      final group = applied[1];
      ((group['items'] as List)[1] as Map)['state'] = true;

      expect(mihonFilterListIsActive(applied, defaults: defaults), isTrue);
      expect(mihonActiveFilterCount(applied, defaults: defaults), 1);
    });

    test('flipping sort direction is active, keeping it is not', () {
      final defaults = _mangaFireDefaults();
      final same = [
        for (final f in defaults) Map<String, dynamic>.from(f),
      ];
      expect(mihonFilterListIsActive(same, defaults: defaults), isFalse);

      same[3] = {
        ...same[3],
        'state': {'index': 0, 'ascending': true},
      };
      expect(mihonFilterListIsActive(same, defaults: defaults), isTrue);
    });

    test('typing text is active, clearing it back to default is not', () {
      final defaults = _mangaFireDefaults();
      final applied = [
        for (final f in defaults) Map<String, dynamic>.from(f),
      ];

      applied[4] = {...applied[4], 'state': '2024'};
      expect(mihonFilterListIsActive(applied, defaults: defaults), isTrue);

      applied[4] = {...applied[4], 'state': '   '};
      expect(mihonFilterListIsActive(applied, defaults: defaults), isFalse);
    });

    test('headers and separators never count as active', () {
      final defaults = [
        {'type': 'header', 'name': 'Filters'},
        {'type': 'separator', 'name': ''},
        {
          'type': 'select',
          'name': 'Status',
          'values': ['All', 'Ongoing'],
          'state': 0,
        },
      ];

      expect(mihonFilterListIsActive(defaults, defaults: defaults), isFalse);
    });

    test('matching survives a reordered list by falling back to names', () {
      final defaults = _mangaFireDefaults();
      final reordered = [
        Map<String, dynamic>.from(defaults[4]),
        Map<String, dynamic>.from(defaults[0]),
        Map<String, dynamic>.from(defaults[1]),
        Map<String, dynamic>.from(defaults[2]),
        Map<String, dynamic>.from(defaults[3]),
      ];

      expect(mihonFilterListIsActive(reordered, defaults: defaults), isFalse);
    });

    test('an empty applied list is never active', () {
      expect(mihonFilterListIsActive(const []), isFalse);
      expect(mihonActiveFilterCount(const [], defaults: const []), 0);
    });

    test('malformed entries degrade instead of throwing', () {
      final garbage = <Map<String, dynamic>>[
        {'type': 'sort', 'name': 'Sort', 'state': 'not-a-map'},
        {'type': 'group', 'name': 'Group', 'items': 'not-a-list'},
        {'type': 'group', 'name': 'Group 2', 'items': [null, 42]},
      ];

      expect(() => mihonFilterListIsActive(garbage), returnsNormally);
      expect(mihonFilterListIsActive(garbage), isFalse);
    });
  });

  group('MihonFilter.withApplied', () {
    test('overlays previously applied values onto fresh defaults', () {
      final defaults = [
        MihonFilterSelect('Status', values: ['All', 'Ongoing', 'Completed']),
        MihonFilterTriState('Action'),
        MihonFilterCheckBox('Completed Only'),
        MihonFilterSort('Order', values: ['Popularity', 'Latest']),
        MihonFilterText('Year'),
        MihonFilterGroup('Genres', items: [
          MihonFilterTriState('Isekai'),
          MihonFilterCheckBox('Romance'),
        ]),
      ];
      final applied = <Map<String, dynamic>>[
        {
          'type': 'select',
          'name': 'Status',
          'values': ['All', 'Ongoing', 'Completed'],
          'state': 2,
        },
        {'type': 'tristate', 'name': 'Action', 'state': 2},
        {'type': 'checkbox', 'name': 'Completed Only', 'state': true},
        {
          'type': 'sort',
          'name': 'Order',
          'values': ['Popularity', 'Latest'],
          'state': {'index': 1, 'ascending': false},
        },
        {'type': 'text', 'name': 'Year', 'state': '2021'},
        {
          'type': 'group',
          'name': 'Genres',
          'items': [
            {'type': 'tristate', 'name': 'Isekai', 'state': 1},
            {'type': 'checkbox', 'name': 'Romance', 'state': true},
          ],
        },
      ];

      final merged = MihonFilter.withApplied(defaults: defaults, applied: applied);

      expect((merged[0] as MihonFilterSelect).state, 2);
      expect((merged[1] as MihonFilterTriState).state, 2);
      expect((merged[2] as MihonFilterCheckBox).state, isTrue);
      expect((merged[3] as MihonFilterSort).selectedIndex, 1);
      expect((merged[3] as MihonFilterSort).ascending, isFalse);
      expect((merged[4] as MihonFilterText).state, '2021');
      final group = merged[5] as MihonFilterGroup;
      expect((group.items[0] as MihonFilterTriState).state, 1);
      expect((group.items[1] as MihonFilterCheckBox).state, isTrue);

      // The pristine defaults must not be mutated in place.
      expect((defaults[0] as MihonFilterSelect).state, 0);
      expect((defaults[2] as MihonFilterCheckBox).state, isFalse);
    });

    test('unknown applied entries are ignored, not fatal', () {
      final defaults = [MihonFilterSelect('Status', values: ['All', 'Ongoing'])];

      final merged = MihonFilter.withApplied(
        defaults: defaults,
        applied: [
          {'type': 'select', 'name': 'Something else', 'values': [], 'state': 1},
          {'type': 'text', 'name': 'Ghost', 'state': 'x'},
        ],
      );

      expect(merged, hasLength(1));
      expect((merged.first as MihonFilterSelect).state, 0);
    });

    test('an empty applied list returns a usable fresh copy', () {
      final defaults = [
        MihonFilterTriState('Action'),
        MihonFilterCheckBox('Completed Only'),
      ];

      final merged = MihonFilter.withApplied(defaults: defaults);
      expect((merged[0] as MihonFilterTriState).state, 0);
      expect((merged[1] as MihonFilterCheckBox).state, isFalse);
    });
  });
}
