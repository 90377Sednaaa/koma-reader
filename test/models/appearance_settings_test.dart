import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/appearance_settings.dart';

void main() {
  group('ThemeModeOption', () {
    test('defines system, light, and dark modes with labels', () {
      expect(ThemeModeOption.values.length, 3);
      expect(ThemeModeOption.system.label, 'System');
      expect(ThemeModeOption.light.label, 'Light');
      expect(ThemeModeOption.dark.label, 'Dark');
    });
  });

  group('AppDateFormat and AppDateFormatter', () {
    final fixedNow = DateTime(2026, 10, 27, 14, 0, 0);

    test('formats relative dates accurately', () {
      final justNow = DateTime(2026, 10, 27, 13, 59, 30);
      expect(
        AppDateFormatter.format(justNow, AppDateFormat.relative, now: fixedNow),
        'Just now',
      );

      final twoHoursAgo = DateTime(2026, 10, 27, 12, 0, 0);
      expect(
        AppDateFormatter.format(twoHoursAgo, AppDateFormat.relative, now: fixedNow),
        '2h ago',
      );

      final threeDaysAgo = DateTime(2026, 10, 24, 14, 0, 0);
      expect(
        AppDateFormatter.format(threeDaysAgo, AppDateFormat.relative, now: fixedNow),
        '3d ago',
      );

      final twoMonthsAgo = DateTime(2026, 8, 27, 14, 0, 0);
      expect(
        AppDateFormatter.format(twoMonthsAgo, AppDateFormat.relative, now: fixedNow),
        '8/27/26',
      );
    });

    test('formats standard M/d/yy', () {
      final date = DateTime(2026, 10, 27);
      expect(
        AppDateFormatter.format(date, AppDateFormat.standard),
        '10/27/26',
      );
    });

    test('formats short MMM d, yyyy', () {
      final date = DateTime(2026, 10, 27);
      expect(
        AppDateFormatter.format(date, AppDateFormat.short),
        'Oct 27, 2026',
      );
    });

    test('formats ISO yyyy-MM-dd', () {
      final date = DateTime(2026, 10, 27);
      expect(
        AppDateFormatter.format(date, AppDateFormat.iso),
        '2026-10-27',
      );
    });

    test('formats dayMonthYear dd/MM/yyyy', () {
      final date = DateTime(2026, 10, 27);
      expect(
        AppDateFormatter.format(date, AppDateFormat.dayMonthYear),
        '27/10/2026',
      );
    });
  });
}
