/// How pages are laid out and advanced in the reader.
///
/// Lives outside the reader screen so device-local services (per-series
/// mode store) and plain widgets (mode icons) can reference it without
/// importing a screen.
enum ReaderMode { ltr, rtl, vertical }

extension ReaderModeLabel on ReaderMode {
  String get label => switch (this) {
        ReaderMode.ltr => 'Left to right',
        ReaderMode.rtl => 'Right to left',
        ReaderMode.vertical => 'Vertical scroll',
      };
}
