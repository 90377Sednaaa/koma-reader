import 'dart:convert';
import 'dart:io';

import 'package:koma/tracker/anilist/anilist_parser.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/fixtures/anilist/$name.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group('parseViewer', () {
    test('reads id, name, avatar', () {
      final viewer = parseViewer(_fixture('viewer'));
      expect(viewer.id, 845211);
      expect(viewer.name, 'KomaReader');
      expect(viewer.avatarUrl, contains('anilist.co'));
    });
  });

  group('parseLibrary', () {
    final entries = parseLibrary(_fixture('library'));

    test('flattens every list', () {
      expect(entries, hasLength(3));
    });

    test('carries progress, volume, and score data', () {
      final onePiece =
          entries.singleWhere((e) => e.media.id == 30013);
      expect(onePiece.progress, 1155);
      expect(onePiece.progressVolumes, 98);
      expect(onePiece.score100, 95);
      expect(onePiece.startedAt, DateTime(2023, 1, 15));
      expect(onePiece.completedAt, isNull); // zero fuzzy date -> null
      expect(
        onePiece.remoteUpdatedAt,
        DateTime.fromMillisecondsSinceEpoch(1724400000 * 1000),
      );
    });

    test('maps statuses through the central registry', () {
      expect(trackerStatusFor(entries[0].statusRaw), TrackerStatus.reading);
      final repeating =
          entries.singleWhere((e) => e.media.id == 98661);
      expect(trackerStatusFor(repeating.statusRaw), TrackerStatus.repeating);
      final planning =
          entries.singleWhere((e) => e.media.id == 104246);
      expect(trackerStatusFor(planning.statusRaw), TrackerStatus.planToRead);
    });

    test('survives missing english titles and null chapters', () {
      final berserk =
          entries.singleWhere((e) => e.media.id == 98661);
      expect(berserk.media.titleEnglish, '');
      expect(berserk.media.totalChapters, isNull);
      expect(berserk.notes, contains('rereading'));
    });

    test('searchableTitles merges titles and synonyms', () {
      final hiki = entries.singleWhere((e) => e.media.id == 104246).media;
      expect(hiki.searchableTitles, contains('Hikikomari'));
      expect(hiki.searchableTitles,
          contains('Mononoke at the Hikikomori Boundary'));
    });

    test('deduplicates media appearing in both standard and custom lists', () {
      final parsed = parseLibrary({
        'data': {
          'MediaListCollection': {
            'lists': [
              {
                'name': 'Reading',
                'entries': [
                  {
                    'id': 1,
                    'status': 'CURRENT',
                    'progress': 10,
                    'updatedAt': 1700000000,
                    'media': {
                      'id': 30013,
                      'title': {'userPreferred': 'One Piece'},
                    },
                  },
                ],
              },
              {
                'name': 'Favorites',
                'entries': [
                  {
                    'id': 1,
                    'status': 'CURRENT',
                    'progress': 12,
                    'updatedAt': 1700000500,
                    'media': {
                      'id': 30013,
                      'title': {'userPreferred': 'One Piece'},
                    },
                  },
                ],
              },
            ],
          },
        },
      });
      expect(parsed, hasLength(1));
      expect(parsed.single.progress, 12);
    });

    test('clamps partial fuzzy dates with null/zero month or day to day 1', () {
      final parsed = parseLibrary({
        'data': {
          'MediaListCollection': {
            'lists': [
              {
                'name': 'Reading',
                'entries': [
                  {
                    'id': 2,
                    'status': 'CURRENT',
                    'progress': 5,
                    'startedAt': {'year': 2024, 'month': null, 'day': null},
                    'completedAt': {'year': 2025, 'month': 5, 'day': 0},
                    'updatedAt': 1700000000,
                    'media': {
                      'id': 500,
                      'title': {'userPreferred': 'Partial Date Manga'},
                    },
                  },
                ],
              },
            ],
          },
        },
      });
      expect(parsed.single.startedAt, DateTime(2024, 1, 1));
      expect(parsed.single.completedAt, DateTime(2025, 5, 1));
    });
  });

  group('parseSaveMutationResult', () {
    test('returns the media id from a successful save', () {
      expect(parseSaveMutationResult(_fixture('save_entry')), 30013);
    });

    test('returns null on errors envelope', () {
      expect(parseSaveMutationResult({
        'errors': [{'message': 'Private rate limit exceeded'}],
      }), isNull);
    });
  });
}
