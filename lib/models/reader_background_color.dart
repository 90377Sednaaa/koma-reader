import 'package:material_ui/material_ui.dart';

/// Canvas background colors for the reader viewport.
enum ReaderBackgroundColor {
  black,
  charcoal,
  sepia,
  white,
}

extension ReaderBackgroundColorValues on ReaderBackgroundColor {
  Color get color => switch (this) {
        ReaderBackgroundColor.black => const Color(0xFF000000),
        ReaderBackgroundColor.charcoal => const Color(0xFF1E1E22),
        ReaderBackgroundColor.sepia => const Color(0xFF2A241F),
        ReaderBackgroundColor.white => const Color(0xFFF5F5F7),
      };

  String get label => switch (this) {
        ReaderBackgroundColor.black => 'Pitch Black (OLED)',
        ReaderBackgroundColor.charcoal => 'Charcoal',
        ReaderBackgroundColor.sepia => 'Sepia',
        ReaderBackgroundColor.white => 'White',
      };
}

ReaderBackgroundColor readerBackgroundColorFromName(String? name) {
  for (final bg in ReaderBackgroundColor.values) {
    if (bg.name == name) return bg;
  }
  return ReaderBackgroundColor.black;
}
