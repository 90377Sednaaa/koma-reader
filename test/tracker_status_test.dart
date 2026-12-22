import 'package:koma/tracker/tracker_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('anilistStatusFor', () {
    test('maps every status to its AniList wire value', () {
      expect(anilistStatusFor(TrackerStatus.reading), 'CURRENT');
      expect(anilistStatusFor(TrackerStatus.completed), 'COMPLETED');
      expect(anilistStatusFor(TrackerStatus.onHold), 'PAUSED');
      expect(anilistStatusFor(TrackerStatus.dropped), 'DROPPED');
      expect(anilistStatusFor(TrackerStatus.planToRead), 'PLANNING');
    });
  });

  group('trackerStatusFor', () {
    test('maps AniList statuses back', () {
      expect(trackerStatusFor('CURRENT'), TrackerStatus.reading);
      expect(trackerStatusFor('COMPLETED'), TrackerStatus.completed);
      expect(trackerStatusFor('PAUSED'), TrackerStatus.onHold);
      expect(trackerStatusFor('DROPPED'), TrackerStatus.dropped);
      expect(trackerStatusFor('PLANNING'), TrackerStatus.planToRead);
    });

    test('REPEATING means the reader is reading again', () {
      expect(trackerStatusFor('REPEATING'), TrackerStatus.repeating);
    });

    test('null and unknown degrade to reading', () {
      expect(trackerStatusFor(null), TrackerStatus.reading);
      expect(trackerStatusFor('SOMETHING_NEW'), TrackerStatus.reading);
    });
  });

  test('labels are human readable', () {
    expect(trackerStatusLabel(TrackerStatus.reading), 'Reading');
    expect(trackerStatusLabel(TrackerStatus.planToRead), 'Plan to Read');
    expect(trackerStatusLabel(TrackerStatus.onHold), 'On Hold');
  });

  group('trackerStatusFromLocalName', () {
    test('parses device-local status names back to statuses', () {
      expect(trackerStatusFromLocalName('reading'), TrackerStatus.reading);
      expect(trackerStatusFromLocalName('completed'), TrackerStatus.completed);
      expect(trackerStatusFromLocalName('onHold'), TrackerStatus.onHold);
      expect(trackerStatusFromLocalName('dropped'), TrackerStatus.dropped);
      expect(trackerStatusFromLocalName('planToRead'), TrackerStatus.planToRead);
    });

    test('empty and unknown names yield null', () {
      expect(trackerStatusFromLocalName(null), isNull);
      expect(trackerStatusFromLocalName(''), isNull);
      expect(trackerStatusFromLocalName('bogus'), isNull);
      // AniList wire values are NOT local names - they must not parse.
      expect(trackerStatusFromLocalName('PAUSED'), isNull);
    });
  });
}
