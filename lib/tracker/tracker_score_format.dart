/// Pure native-scale formatting & conversion helpers for per-tracker scores.
///
/// Internal storage across Koma remains normalized `score100` (`0..100`), while
/// UI pickers and displays render each tracker's configured format cleanly.
library;

/// Canonical score format keys supported by Koma.
const String kScoreFormatPoint100 = 'POINT_100';
const String kScoreFormatPoint10Decimal = 'POINT_10_DECIMAL';
const String kScoreFormatPoint10 = 'POINT_10';
const String kScoreFormatPoint5 = 'POINT_5';
const String kScoreFormatPoint3 = 'POINT_3';
const String kScoreFormatHalfStars = 'HALF_STARS';

/// Default score format for a given tracker service ID (`anilist`, `mal`, etc.).
String defaultScoreFormatForTracker(String trackerId) => switch (trackerId) {
      'kitsu' => kScoreFormatHalfStars,
      'mal' => kScoreFormatPoint10,
      'mangaupdates' => kScoreFormatPoint10Decimal,
      _ => kScoreFormatPoint100,
    };

/// Formats a normalized `score100` (`0..100`) into the tracker's native label.
String formatTrackerScore(double score100, String format) {
  final clamped = score100.clamp(0.0, 100.0);
  if (clamped <= 0) return 'Unrated';
  return switch (format) {
    kScoreFormatPoint100 => '${clamped.round()}/100',
    kScoreFormatPoint10Decimal => '${(clamped / 10.0).toStringAsFixed(1)}/10',
    kScoreFormatPoint10 => '${(clamped / 10.0).round()}/10',
    kScoreFormatPoint5 => '${(clamped / 20.0).round()}/5',
    kScoreFormatPoint3 => '${_point3From100(clamped)}/3',
    kScoreFormatHalfStars =>
      '${((clamped / 10.0) * 2).round() / 2.0 == (((clamped / 10.0) * 2).round() ~/ 2) ? (((clamped / 10.0) * 2).round() ~/ 2).toString() : (((clamped / 10.0) * 2).round() / 2.0).toStringAsFixed(1)}/10',
    _ => '${clamped.round()}/100',
  };
}

/// Converts a native-scale value back to normalized `score100` (`0..100`).
double normalizeTrackerScore(double nativeValue, String format) {
  if (nativeValue <= 0) return 0;
  return switch (format) {
    kScoreFormatPoint100 => nativeValue.clamp(0.0, 100.0),
    kScoreFormatPoint10Decimal ||
    kScoreFormatPoint10 ||
    kScoreFormatHalfStars =>
      (nativeValue * 10.0).clamp(0.0, 100.0),
    kScoreFormatPoint5 => (nativeValue * 20.0).clamp(0.0, 100.0),
    kScoreFormatPoint3 => switch (nativeValue.round()) {
        1 => 35.0,
        2 => 60.0,
        >= 3 => 85.0,
        _ => 0.0,
      },
    _ => nativeValue.clamp(0.0, 100.0),
  };
}

/// Maximum native slider/picker value for [format].
double maxNativeScoreForFormat(String format) => switch (format) {
      kScoreFormatPoint100 => 100.0,
      kScoreFormatPoint10Decimal ||
      kScoreFormatPoint10 ||
      kScoreFormatHalfStars =>
        10.0,
      kScoreFormatPoint5 => 5.0,
      kScoreFormatPoint3 => 3.0,
      _ => 100.0,
    };

/// Step count (divisions) for a native score slider matching [format].
int scoreDivisionsForFormat(String format) => switch (format) {
      kScoreFormatPoint100 => 100,
      kScoreFormatPoint10Decimal => 100,
      kScoreFormatPoint10 => 10,
      kScoreFormatHalfStars => 20,
      kScoreFormatPoint5 => 5,
      kScoreFormatPoint3 => 3,
      _ => 100,
    };

int _point3From100(double score100) {
  if (score100 <= 35) return 1;
  if (score100 <= 60) return 2;
  return 3;
}
