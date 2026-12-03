import 'package:intl/intl.dart';

/// Available theme modes for the app.
enum ThemeModeOption {
  system,
  light,
  dark;

  String get label => switch (this) {
        ThemeModeOption.system => 'System',
        ThemeModeOption.light => 'Light',
        ThemeModeOption.dark => 'Dark',
      };
}

/// Date formatting styles for chapter and update timestamps.
enum AppDateFormat {
  relative,
  standard,
  short,
  iso,
  dayMonthYear;

  String get label => switch (this) {
        AppDateFormat.relative => 'Relative (e.g. 2 hours ago)',
        AppDateFormat.standard => 'Default (M/d/yy)',
        AppDateFormat.short => 'Short (MMM d, yyyy)',
        AppDateFormat.iso => 'ISO 8601 (yyyy-MM-dd)',
        AppDateFormat.dayMonthYear => 'Day/Month/Year (dd/MM/yyyy)',
      };
}

/// Formats date and time instances according to [AppDateFormat].
class AppDateFormatter {
  AppDateFormatter._();

  /// Formats [date] using [format]. [now] can be injected for deterministic
  /// test assertions.
  static String format(
    DateTime date,
    AppDateFormat format, {
    DateTime? now,
  }) {
    switch (format) {
      case AppDateFormat.relative:
        return _formatRelative(date, now: now ?? DateTime.now());
      case AppDateFormat.standard:
        return DateFormat('M/d/yy').format(date);
      case AppDateFormat.short:
        return DateFormat('MMM d, yyyy').format(date);
      case AppDateFormat.iso:
        return DateFormat('yyyy-MM-dd').format(date);
      case AppDateFormat.dayMonthYear:
        return DateFormat('dd/MM/yyyy').format(date);
    }
  }

  static String _formatRelative(DateTime date, {required DateTime now}) {
    final diff = now.difference(date);
    if (diff.isNegative) {
      return DateFormat('M/d/yy').format(date);
    }
    if (diff.inSeconds < 60) {
      return 'Just now';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return '${diff.inHours}h ago';
    }
    if (diff.inDays < 7) {
      return '${diff.inDays}d ago';
    }
    return DateFormat('M/d/yy').format(date);
  }
}
