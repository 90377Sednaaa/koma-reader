import 'dart:ui';

/// Zero-decode-cost color filter presets applied over the reader page canvas.
enum ReaderColorFilter {
  none,
  sepia,
  grayscale,
  invert,
}

extension ReaderColorFilterX on ReaderColorFilter {
  String get label => switch (this) {
        ReaderColorFilter.none => 'None',
        ReaderColorFilter.sepia => 'Warm',
        ReaderColorFilter.grayscale => 'Grayscale',
        ReaderColorFilter.invert => 'Invert',
      };

  /// Returns the GPU-side [ColorFilter] matrix for this preset, or `null` for
  /// [ReaderColorFilter.none].
  ColorFilter? get colorFilter => switch (this) {
        ReaderColorFilter.none => null,
        ReaderColorFilter.sepia => const ColorFilter.matrix(<double>[
            0.393, 0.769, 0.189, 0, 0,
            0.349, 0.686, 0.168, 0, 0,
            0.272, 0.534, 0.131, 0, 0,
            0, 0, 0, 1, 0,
          ]),
        ReaderColorFilter.grayscale => const ColorFilter.matrix(<double>[
            0.2126, 0.7152, 0.0722, 0, 0,
            0.2126, 0.7152, 0.0722, 0, 0,
            0.2126, 0.7152, 0.0722, 0, 0,
            0, 0, 0, 1, 0,
          ]),
        ReaderColorFilter.invert => const ColorFilter.matrix(<double>[
            -1, 0, 0, 0, 255,
            0, -1, 0, 0, 255,
            0, 0, -1, 0, 255,
            0, 0, 0, 1, 0,
          ]),
      };
}

ReaderColorFilter readerColorFilterFromName(String? name) {
  if (name == null || name.isEmpty) return ReaderColorFilter.none;
  for (final value in ReaderColorFilter.values) {
    if (value.name == name) return value;
  }
  return ReaderColorFilter.none;
}
